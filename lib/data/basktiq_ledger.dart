import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'rebalance_fill_reconciler.dart';

/// Local, transactional ledger foundation for BasktIQ.
///
/// Each basket owns an independent holding quantity and cost basis in
/// [basket_holdings]. The same symbol may be held independently in multiple
/// baskets. Wallet cash is one shared ledger.
class BasktIqLedger {
  BasktIqLedger._();

  static final BasktIqLedger instance = BasktIqLedger._();
  Database? _database;

  static const _databaseFileName = 'basktiq_ledger.db';

  Future<Database> get database async {
    if (_database != null) return _database!;
    final root = await getDatabasesPath();
    final db = await openDatabase(
      p.join(root, _databaseFileName),
      version: 5,
      onCreate: _createSchema,
      onUpgrade: _upgradeSchema,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
    _database = db;
    return db;
  }

  Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE baskets (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        target_status TEXT NOT NULL DEFAULT 'draft'
          CHECK (target_status IN ('draft', 'active')),
        created_at TEXT NOT NULL,
        archived_at TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE basket_targets (
        basket_id TEXT NOT NULL,
        target_version INTEGER NOT NULL,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        target_weight REAL NOT NULL CHECK (target_weight > 0 AND target_weight <= 100),
        effective_at TEXT NOT NULL,
        PRIMARY KEY (basket_id, target_version, symbol, exchange),
        FOREIGN KEY (basket_id) REFERENCES baskets(id),
        FOREIGN KEY (symbol, exchange) REFERENCES securities(symbol, exchange)
      )
    ''');
    await db.execute('''
      CREATE TABLE securities (
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        isin TEXT,
        company_name TEXT NOT NULL,
        PRIMARY KEY (symbol, exchange)
      )
    ''');
    await db.execute('''
      CREATE TABLE basket_holdings (
        basket_id TEXT NOT NULL,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK (quantity >= 0),
        average_cost REAL NOT NULL DEFAULT 0 CHECK (average_cost >= 0),
        excluded_from_target INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (basket_id, symbol, exchange),
        FOREIGN KEY (basket_id) REFERENCES baskets(id),
        FOREIGN KEY (symbol, exchange)
          REFERENCES securities(symbol, exchange)
      )
    ''');
    await db.execute('''
      CREATE TABLE ledger_transactions (
        id TEXT PRIMARY KEY,
        source_trade_id TEXT UNIQUE,
        basket_id TEXT,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        side TEXT NOT NULL CHECK (side IN ('BUY', 'SELL', 'OPENING', 'TRANSFER_IN', 'TRANSFER_OUT')),
        quantity INTEGER NOT NULL CHECK (quantity > 0),
        price REAL NOT NULL CHECK (price >= 0),
        charges REAL NOT NULL DEFAULT 0 CHECK (charges >= 0),
        executed_at TEXT NOT NULL,
        source TEXT NOT NULL,
        FOREIGN KEY (basket_id) REFERENCES baskets(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE wallet_entries (
        id TEXT PRIMARY KEY,
        source_trade_id TEXT UNIQUE,
        entry_type TEXT NOT NULL,
        amount REAL NOT NULL,
        effective_at TEXT NOT NULL,
        note TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE rebalance_plans (
        id TEXT PRIMARY KEY,
        basket_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN
          ('PROPOSED','APPROVED','PARTIAL','EXECUTED','CANCELLED','EXPIRED')),
        expires_at TEXT,
        created_at TEXT NOT NULL,
        mode TEXT NOT NULL DEFAULT 'full',
        starting_holdings_value REAL NOT NULL DEFAULT 0,
        additional_cash REAL NOT NULL DEFAULT 0,
        sell_proceeds REAL NOT NULL DEFAULT 0,
        buy_value REAL NOT NULL DEFAULT 0,
        cash_remaining REAL NOT NULL DEFAULT 0,
        FOREIGN KEY (basket_id) REFERENCES baskets(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE rebalance_plan_lines (
        plan_id TEXT NOT NULL,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        company_name TEXT NOT NULL,
        target_weight REAL NOT NULL,
        reference_price REAL NOT NULL CHECK (reference_price > 0),
        current_quantity INTEGER NOT NULL CHECK (current_quantity >= 0),
        target_value REAL NOT NULL,
        proposed_buy INTEGER NOT NULL CHECK (proposed_buy >= 0),
        proposed_sell INTEGER NOT NULL CHECK (proposed_sell >= 0),
        projected_quantity INTEGER NOT NULL CHECK (projected_quantity >= 0),
        projected_value REAL NOT NULL,
        PRIMARY KEY (plan_id, symbol, exchange),
        FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE rebalance_plan_fills (
        transaction_id TEXT PRIMARY KEY,
        source_trade_id TEXT NOT NULL UNIQUE,
        plan_id TEXT NOT NULL,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        side TEXT NOT NULL CHECK (side IN ('BUY','SELL')),
        quantity INTEGER NOT NULL CHECK (quantity > 0),
        price REAL NOT NULL CHECK (price > 0),
        charges REAL NOT NULL DEFAULT 0 CHECK (charges >= 0),
        executed_at TEXT NOT NULL,
        FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE cash_reservations (
        plan_id TEXT PRIMARY KEY,
        reserved_amount REAL NOT NULL CHECK (reserved_amount >= 0),
        remaining_amount REAL NOT NULL CHECK (remaining_amount >= 0),
        FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE daily_snapshots (
        scope_type TEXT NOT NULL CHECK (scope_type IN ('PORTFOLIO','BASKET')),
        scope_id TEXT NOT NULL,
        valuation_date TEXT NOT NULL,
        market_value REAL NOT NULL,
        cash_value REAL NOT NULL DEFAULT 0,
        realised_pnl REAL NOT NULL DEFAULT 0,
        unrealised_pnl REAL NOT NULL DEFAULT 0,
        PRIMARY KEY (scope_type, scope_id, valuation_date)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_transactions_date ON ledger_transactions(executed_at)',
    );
    await db.execute('CREATE INDEX idx_rebalance_fills_plan ON rebalance_plan_fills(plan_id, symbol, exchange, side)');
    await db.execute(
      'CREATE INDEX idx_basket_holdings_security ON basket_holdings(symbol, exchange)',
    );
  }

  Future<void> _upgradeSchema(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE basket_targets (
          basket_id TEXT NOT NULL,
          target_version INTEGER NOT NULL,
          symbol TEXT NOT NULL,
          exchange TEXT NOT NULL,
          target_weight REAL NOT NULL CHECK (target_weight > 0 AND target_weight <= 100),
          effective_at TEXT NOT NULL,
          PRIMARY KEY (basket_id, target_version, symbol, exchange),
          FOREIGN KEY (basket_id) REFERENCES baskets(id),
          FOREIGN KEY (symbol, exchange) REFERENCES securities(symbol, exchange)
        )
      ''');
    }
    if (oldVersion < 3) {
      await db.execute("ALTER TABLE rebalance_plans ADD COLUMN mode TEXT NOT NULL DEFAULT 'full'");
      await db.execute('ALTER TABLE rebalance_plans ADD COLUMN starting_holdings_value REAL NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE rebalance_plans ADD COLUMN additional_cash REAL NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE rebalance_plans ADD COLUMN sell_proceeds REAL NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE rebalance_plans ADD COLUMN buy_value REAL NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE rebalance_plans ADD COLUMN cash_remaining REAL NOT NULL DEFAULT 0');
      await db.execute('''
        CREATE TABLE rebalance_plan_lines (
          plan_id TEXT NOT NULL,
          symbol TEXT NOT NULL,
          exchange TEXT NOT NULL,
          company_name TEXT NOT NULL,
          target_weight REAL NOT NULL,
          reference_price REAL NOT NULL CHECK (reference_price > 0),
          current_quantity INTEGER NOT NULL CHECK (current_quantity >= 0),
          target_value REAL NOT NULL,
          proposed_buy INTEGER NOT NULL CHECK (proposed_buy >= 0),
          proposed_sell INTEGER NOT NULL CHECK (proposed_sell >= 0),
          projected_quantity INTEGER NOT NULL CHECK (projected_quantity >= 0),
          projected_value REAL NOT NULL,
          PRIMARY KEY (plan_id, symbol, exchange),
          FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id) ON DELETE CASCADE
        )
      ''');
    }
    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE rebalance_plan_fills (
          transaction_id TEXT PRIMARY KEY,
          source_trade_id TEXT NOT NULL UNIQUE,
          plan_id TEXT NOT NULL,
          symbol TEXT NOT NULL,
          exchange TEXT NOT NULL,
          side TEXT NOT NULL CHECK (side IN ('BUY','SELL')),
          quantity INTEGER NOT NULL CHECK (quantity > 0),
          price REAL NOT NULL CHECK (price > 0),
          charges REAL NOT NULL DEFAULT 0 CHECK (charges >= 0),
          executed_at TEXT NOT NULL,
          FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id)
        )
      ''');
      await db.execute('CREATE INDEX idx_rebalance_fills_plan ON rebalance_plan_fills(plan_id, symbol, exchange, side)');
    }
    if (oldVersion < 5) {
      await db.execute('''
        CREATE TABLE cash_reservations (
          plan_id TEXT PRIMARY KEY,
          reserved_amount REAL NOT NULL CHECK (reserved_amount >= 0),
          remaining_amount REAL NOT NULL CHECK (remaining_amount >= 0),
          FOREIGN KEY (plan_id) REFERENCES rebalance_plans(id)
        )
      ''');
    }
  }

  Future<void> createBasket({
    required String id,
    required String name,
    required bool targetsAreValid,
  }) async {
    final db = await database;
    await db.insert('baskets', {
      'id': id,
      'name': name.trim(),
      'target_status': targetsAreValid ? 'active' : 'draft',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> upsertSecurity({
    required String symbol,
    required String exchange,
    required String companyName,
    String? isin,
  }) async {
    final db = await database;
    await db.insert(
      'securities',
      {
        'symbol': symbol.trim().toUpperCase(),
        'exchange': exchange.trim().toUpperCase(),
        'isin': isin,
        'company_name': companyName.trim(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    await db.update(
      'securities',
      {'company_name': companyName.trim(), if (isin != null) 'isin': isin},
      where: 'symbol = ? AND exchange = ?',
      whereArgs: [symbol.trim().toUpperCase(), exchange.trim().toUpperCase()],
    );
  }

  /// Creates a basket and its first target version atomically.
  Future<int> createBasketWithTargets({
    required String id,
    required String name,
    required List<Map<String, Object?>> targets,
    required DateTime effectiveAt,
  }) async {
    if (name.trim().isEmpty || targets.isEmpty) {
      throw ArgumentError('Basket name and at least one target are required.');
    }
    final total = targets.fold<double>(
      0, (sum, row) => sum + (row['target_weight'] as num).toDouble());
    if ((total - 100).abs() > 0.05 ||
        targets.any((row) => (row['target_weight'] as num).toDouble() <= 0)) {
      throw ArgumentError('Target weights must total 100%.');
    }
    final db = await database;
    return db.transaction((txn) async {
      await txn.insert('baskets', {
        'id': id,
        'name': name.trim(),
        'target_status': 'active',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      final timestamp = effectiveAt.toUtc().toIso8601String();
      for (final row in targets) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final companyName = (row['company_name'] as String?) ?? symbol;
        await txn.insert('securities', {
          'symbol': symbol,
          'exchange': exchange,
          'isin': row['isin'],
          'company_name': companyName.trim(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.update('securities', {
          'company_name': companyName.trim(),
          if (row['isin'] != null) 'isin': row['isin'],
        }, where: 'symbol = ? AND exchange = ?', whereArgs: [symbol, exchange]);
        await txn.insert('basket_targets', {
          'basket_id': id,
          'target_version': 1,
          'symbol': symbol,
          'exchange': exchange,
          'target_weight': row['target_weight'],
          'effective_at': timestamp,
        });
      }
      return 1;
    });
  }

  /// Creates a basket, its target version and complete trade history atomically.
  /// A bad trade cannot leave an empty or partially imported basket.
  Future<int> createBasketWithTargetsAndTrades({
    required String id,
    required String name,
    required List<Map<String, Object?>> targets,
    required DateTime effectiveAt,
    required List<Map<String, Object?>> trades,
  }) async {
    if (name.trim().isEmpty || targets.isEmpty) {
      throw ArgumentError('Basket name and at least one target are required.');
    }
    final total = targets.fold<double>(0,
        (sum, row) => sum + (row['target_weight'] as num).toDouble());
    if ((total - 100).abs() > 0.05 ||
        targets.any((row) {
          final weight = (row['target_weight'] as num).toDouble();
          return !weight.isFinite || weight <= 0 || weight > 100;
        })) {
      throw ArgumentError('Target weights must total 100%.');
    }
    final seenReferences = <String>{};
    final seenTransactionIds = <String>{};
    final running = <String, int>{};
    for (final trade in trades) {
      final symbol = (trade['symbol'] as String).trim().toUpperCase();
      final exchange = ((trade['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
      final side = (trade['side'] as String).trim().toUpperCase();
      final rawQuantity = trade['quantity'] as num;
      if (!rawQuantity.isFinite || rawQuantity.toDouble() != rawQuantity.toInt().toDouble()) {
        throw ArgumentError('Equity trade quantities must be finite whole shares.');
      }
      final quantity = rawQuantity.toInt();
      final price = (trade['price'] as num).toDouble();
      final charges = ((trade['charges'] as num?) ?? 0).toDouble();
      final sourceId = (trade['source_trade_id'] as String).trim();
      final transactionId = (trade['transaction_id'] as String).trim();
      if (symbol.isEmpty || exchange.isEmpty || sourceId.isEmpty || transactionId.isEmpty ||
          !seenReferences.add(sourceId) || !seenTransactionIds.add(transactionId)) {
        throw ArgumentError('Tradebook contains a missing or duplicate trade reference.');
      }
      if (side != 'BUY' && side != 'SELL') throw ArgumentError('Unsupported trade side for ' + symbol + '.');
      _validateTrade(quantity, price, charges);
      final key = exchange + '::' + symbol;
      final current = running[key] ?? 0;
      if (side == 'SELL' && current < quantity) {
        throw StateError('Tradebook sells ' + quantity.toString() + ' ' + symbol + ' before enough buys are present. Upload the complete long-position history.');
      }
      running[key] = side == 'BUY' ? current + quantity : current - quantity;
    }

    final db = await database;
    return db.transaction((txn) async {
      await txn.insert('baskets', {
        'id': id, 'name': name.trim(), 'target_status': 'active',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      final timestamp = effectiveAt.toUtc().toIso8601String();
      for (final row in targets) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final companyName = (row['company_name'] as String?) ?? symbol;
        if (symbol.isEmpty || exchange.isEmpty) {
          throw ArgumentError('Target symbol and exchange are required.');
        }
        await txn.insert('securities', {
          'symbol': symbol, 'exchange': exchange,
          'isin': row['isin'], 'company_name': companyName.trim(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.update('securities', {
          'company_name': companyName.trim(),
          if (row['isin'] != null) 'isin': row['isin'],
        }, where: 'symbol = ? AND exchange = ?', whereArgs: [symbol, exchange]);
        await txn.insert('basket_targets', {
          'basket_id': id, 'target_version': 1, 'symbol': symbol,
          'exchange': exchange, 'target_weight': row['target_weight'],
          'effective_at': timestamp,
        });
      }
      for (final trade in trades) {
        final symbol = (trade['symbol'] as String).trim().toUpperCase();
        final exchange = ((trade['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final side = (trade['side'] as String).trim().toUpperCase();
        final quantity = (trade['quantity'] as num).toInt();
        final price = (trade['price'] as num).toDouble();
        final charges = ((trade['charges'] as num?) ?? 0).toDouble();
        await txn.insert('securities', {
          'symbol': symbol, 'exchange': exchange,
          'company_name': trade['company_name'] ?? symbol, 'isin': trade['isin'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final allocation = await _allocation(txn, id, [symbol, exchange]);
        if (side == 'SELL' && allocation.quantity < quantity) {
          throw StateError('SELL of ' + quantity.toString() + ' ' + symbol +
              ' exceeds imported quantity ' + allocation.quantity.toString() + '.');
        }
        final nextQuantity = side == 'BUY'
            ? allocation.quantity + quantity
            : allocation.quantity - quantity;
        final nextAverage = side == 'BUY'
            ? (allocation.quantity * allocation.averageCost + quantity * price + charges) / nextQuantity
            : allocation.averageCost;
        await txn.insert('basket_holdings', {
          'basket_id': id, 'symbol': symbol, 'exchange': exchange,
          'quantity': nextQuantity, 'average_cost': nextQuantity == 0 ? 0.0 : nextAverage,
          'excluded_from_target': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('ledger_transactions', {
          'id': trade['transaction_id'], 'source_trade_id': trade['source_trade_id'],
          'basket_id': id, 'symbol': symbol, 'exchange': exchange,
          'side': side, 'quantity': quantity, 'price': price, 'charges': charges,
          'executed_at': (trade['executed_at'] as DateTime).toUtc().toIso8601String(),
          'source': 'TRADEBOOK_IMPORT',
        });
      }
      return 1;
    });
  }

  /// Saves a complete target version for a basket. Existing versions remain
  /// immutable so past rebalance decisions can be reconstructed.
  Future<int> saveBasketTargets({
    required String basketId,
    required List<Map<String, Object?>> targets,
    required DateTime effectiveAt,
  }) async {
    if (targets.isEmpty) throw ArgumentError('At least one target is required.');
    final total = targets.fold<double>(
      0, (sum, row) => sum + (row['target_weight'] as num).toDouble());
    if ((total - 100).abs() > 0.05 ||
        targets.any((row) => (row['target_weight'] as num).toDouble() <= 0)) {
      throw ArgumentError('Target weights must total 100%.');
    }
    final db = await database;
    return db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      final versionRows = await txn.rawQuery(
        'SELECT COALESCE(MAX(target_version), 0) AS version FROM basket_targets WHERE basket_id = ?',
        [basketId],
      );
      final version = (versionRows.first['version'] as int) + 1;
      final timestamp = effectiveAt.toUtc().toIso8601String();
      for (final row in targets) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        await _requireSecurity(txn, symbol, exchange);
        await txn.insert('basket_targets', {
          'basket_id': basketId,
          'target_version': version,
          'symbol': symbol,
          'exchange': exchange,
          'target_weight': row['target_weight'],
          'effective_at': timestamp,
        });
      }
      return version;
    });
  }

  Future<List<Map<String, Object?>>> basketTargets(String basketId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''SELECT t.target_version, t.symbol, t.exchange, t.target_weight,
                t.effective_at, s.company_name
         FROM basket_targets t
         JOIN securities s ON s.symbol = t.symbol AND s.exchange = t.exchange
         WHERE t.basket_id = ? AND t.target_version = (
           SELECT MAX(target_version) FROM basket_targets WHERE basket_id = ?
         )
         ORDER BY t.target_weight DESC''',
      [basketId, basketId],
    );
    return rows;
  }

  /// Imports a broker trade into one selected basket without changing the
  /// shared cash wallet. Historical deposits/withdrawals are not present in a
  /// tradebook, so inventing wallet cash movements here would be misleading.
  /// The source reference makes repeated imports idempotent.
  Future<bool> importHistoricalTrade({
    required String transactionId,
    required String sourceTradeId,
    required String basketId,
    required String symbol,
    required String exchange,
    required String side,
    required int quantity,
    required double price,
    double charges = 0,
    required DateTime executedAt,
    String? companyName,
    String? isin,
  }) async {
    _validateTrade(quantity, price, charges);
    final normalizedSide = side.toUpperCase();
    if (normalizedSide != 'BUY' && normalizedSide != 'SELL') {
      throw ArgumentError('Historical trade side must be BUY or SELL.');
    }
    final db = await database;
    return db.transaction((txn) async {
      final duplicate = await txn.query('ledger_transactions',
          where: 'source_trade_id = ?', whereArgs: [sourceTradeId]);
      if (duplicate.isNotEmpty) {
        final existing = duplicate.single;
        final sameTrade = existing['basket_id'] == basketId &&
            existing['symbol'] == symbol.toUpperCase() &&
            existing['exchange'] == exchange.toUpperCase() &&
            existing['side'] == normalizedSide &&
            existing['quantity'] == quantity &&
            ((existing['price'] as num).toDouble() - price).abs() < 0.0000001 &&
            ((existing['charges'] as num).toDouble() - charges).abs() < 0.0000001 &&
            existing['executed_at'] ==
                executedAt.toUtc().toIso8601String();
        if (!sameTrade) {
          throw StateError(
            'Broker trade reference $sourceTradeId already exists with different trade details.',
          );
        }
        return false;
      }
      await _requireBasket(txn, basketId);
      await txn.insert('securities', {
        'symbol': symbol.toUpperCase(),
        'exchange': exchange.toUpperCase(),
        'company_name': companyName ?? symbol.toUpperCase(),
        'isin': isin,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      final key = [symbol.toUpperCase(), exchange.toUpperCase()];
      final allocation = await _allocation(txn, basketId, key);
      if (normalizedSide == 'SELL' && allocation.quantity < quantity) {
        throw StateError('Imported SELL of $quantity $symbol exceeds the $basketId basket holding of ${allocation.quantity}. Check the selected basket and tradebook date range.');
      }
      final nextQty = normalizedSide == 'BUY'
          ? allocation.quantity + quantity
          : allocation.quantity - quantity;
      final nextAverage = normalizedSide == 'BUY'
          ? ((allocation.quantity * allocation.averageCost) + quantity * price + charges) / nextQty
          : allocation.averageCost;
      await txn.insert('basket_holdings', {
        'basket_id': basketId,
        'symbol': key[0],
        'exchange': key[1],
        'quantity': nextQty,
        'average_cost': nextQty == 0 ? 0.0 : nextAverage,
        'excluded_from_target': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('ledger_transactions', {
        'id': transactionId,
        'source_trade_id': sourceTradeId,
        'basket_id': basketId,
        'symbol': key[0],
        'exchange': key[1],
        'side': normalizedSide,
        'quantity': quantity,
        'price': price,
        'charges': charges,
        'executed_at': executedAt.toUtc().toIso8601String(),
        'source': 'TRADEBOOK_IMPORT',
      });
      await _assertAllocationInvariant(txn, key[0], key[1]);
      return true;
    });
  }

  /// Atomically appends a single-day broker contract note to an existing
  /// basket. Exact repeated broker rows are no-ops; conflicting reuse of a
  /// broker reference or any invalid SELL aborts the entire batch.
  Future<int> importHistoricalTrades({
    required String basketId,
    required List<Map<String, Object?>> trades,
  }) async {
    if (trades.isEmpty) return 0;
    final db = await database;
    return db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      final seenReferences = <String>{};
      final seenTransactionIds = <String>{};
      var importedCount = 0;
      for (final trade in trades) {
        final transactionId =
            (trade['transaction_id'] as String?)?.trim() ?? '';
        final sourceTradeId =
            (trade['source_trade_id'] as String?)?.trim() ?? '';
        final symbol = (trade['symbol'] as String).trim().toUpperCase();
        final exchange =
            ((trade['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final side = (trade['side'] as String).trim().toUpperCase();
        final quantityValue = trade['quantity'] as num;
        if (!quantityValue.isFinite ||
            quantityValue.toDouble() != quantityValue.toInt().toDouble()) {
          throw ArgumentError('Equity trade quantities must be whole shares.');
        }
        final quantity = quantityValue.toInt();
        final price = (trade['price'] as num).toDouble();
        final charges = ((trade['charges'] as num?) ?? 0).toDouble();
        final executedAt = trade['executed_at'];
        if (transactionId.isEmpty ||
            sourceTradeId.isEmpty ||
            symbol.isEmpty ||
            exchange.isEmpty ||
            !seenReferences.add(sourceTradeId) ||
            !seenTransactionIds.add(transactionId) ||
            executedAt is! DateTime) {
          throw ArgumentError(
            'The contract note contains a missing or duplicate trade reference, ID or execution date.',
          );
        }
        if (side != 'BUY' && side != 'SELL') {
          throw ArgumentError('Unsupported contract-note trade side for $symbol.');
        }
        _validateTrade(quantity, price, charges);

        final duplicate = await txn.query(
          'ledger_transactions',
          where: 'source_trade_id = ?',
          whereArgs: [sourceTradeId],
        );
        if (duplicate.isNotEmpty) {
          final existing = duplicate.single;
          final sameTrade = existing['basket_id'] == basketId &&
              existing['symbol'] == symbol &&
              existing['exchange'] == exchange &&
              existing['side'] == side &&
              existing['quantity'] == quantity &&
              ((existing['price'] as num).toDouble() - price).abs() <
                  0.0000001 &&
              ((existing['charges'] as num).toDouble() - charges).abs() <
                  0.0000001 &&
              existing['executed_at'] ==
                  executedAt.toUtc().toIso8601String();
          if (!sameTrade) {
            throw StateError(
              'Broker trade reference $sourceTradeId already exists with different trade details.',
            );
          }
          continue;
        }

        final duplicateId = await txn.query(
          'ledger_transactions',
          where: 'id = ?',
          whereArgs: [transactionId],
        );
        if (duplicateId.isNotEmpty) {
          throw StateError('Transaction ID $transactionId is already in use.');
        }
        await txn.insert('securities', {
          'symbol': symbol,
          'exchange': exchange,
          'company_name': trade['company_name'] ?? symbol,
          'isin': trade['isin'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final allocation = await _allocation(txn, basketId, [symbol, exchange]);
        if (side == 'SELL' && allocation.quantity < quantity) {
          throw StateError(
            'Contract note SELL of ' +
                quantity.toString() +
                ' ' +
                symbol +
                ' exceeds the existing basket holding of ' +
                allocation.quantity.toString() +
                '. The entire import was cancelled.',
          );
        }
        final nextQuantity = side == 'BUY'
            ? allocation.quantity + quantity
            : allocation.quantity - quantity;
        final nextAverage = side == 'BUY'
            ? (allocation.quantity * allocation.averageCost +
                    quantity * price +
                    charges) /
                nextQuantity
            : allocation.averageCost;
        await txn.insert('basket_holdings', {
          'basket_id': basketId,
          'symbol': symbol,
          'exchange': exchange,
          'quantity': nextQuantity,
          'average_cost': nextQuantity == 0 ? 0.0 : nextAverage,
          'excluded_from_target': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('ledger_transactions', {
          'id': transactionId,
          'source_trade_id': sourceTradeId,
          'basket_id': basketId,
          'symbol': symbol,
          'exchange': exchange,
          'side': side,
          'quantity': quantity,
          'price': price,
          'charges': charges,
          'executed_at': executedAt.toUtc().toIso8601String(),
          'source': 'CONTRACT_NOTE_IMPORT',
        });
        importedCount++;
      }
      return importedCount;
    });
  }

  /// Read-only preflight for a tradebook rebuild. It verifies every saved
  /// rebalance fill can be linked to exactly one broker row without changing
  /// holdings, transactions or execution records.
  Future<Map<String, Object?>> previewTradebookReconciliation({
    required String basketId,
    required List<Map<String, Object?>> trades,
  }) async {
    final db = await database;
    final basketRows = await db.query(
      'baskets',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [basketId],
      limit: 1,
    );
    if (basketRows.isEmpty) {
      throw StateError('Basket $basketId does not exist.');
    }
    final trackedFills = await db.rawQuery(
      '''SELECT f.* FROM rebalance_plan_fills f
         INNER JOIN rebalance_plans p ON p.id = f.plan_id
         WHERE p.basket_id = ?''',
      [basketId],
    );
    final matches = RebalanceFillReconciler.reconcile(
      trackedFills: trackedFills,
      trades: trades,
    );
    return {
      'tracked_fills': trackedFills.length,
      'matched_fills': matches.length,
      'all_matched': matches.length == trackedFills.length,
    };
  }

  /// Atomically replaces a basket from a complete broker tradebook.
  /// Any failed fill or invalid position rolls back the reset and all inserts.
  Future<int> replaceBasketFromTradebook({
    required String basketId,
    required List<Map<String, Object?>> trades,
    required List<Map<String, Object?>> positions,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      final seenReferences = <String>{};
      final seenTransactionIds = <String>{};
      final replayedQuantities = <String, int>{};
      final replayedAverageCosts = <String, double>{};
      for (final trade in trades) {
        final sourceId = (trade['source_trade_id'] as String).trim();
        final transactionId = (trade['transaction_id'] as String?)?.trim() ?? '';
        final symbol = (trade['symbol'] as String).trim().toUpperCase();
        final exchange = ((trade['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final side = (trade['side'] as String).trim().toUpperCase();
        final rawQuantity = trade['quantity'] as num;
        if (!rawQuantity.isFinite || rawQuantity.toDouble() != rawQuantity.toInt().toDouble()) {
          throw ArgumentError('Equity trade quantities must be finite whole shares.');
        }
        final quantity = rawQuantity.toInt();
        final price = (trade['price'] as num).toDouble();
        final charges = ((trade['charges'] as num?) ?? 0).toDouble();
        if (sourceId.isEmpty || !seenReferences.add(sourceId)) {
          throw StateError('Tradebook contains a duplicate or empty trade reference: ${sourceId}');
        }
        if (transactionId.isEmpty || !seenTransactionIds.add(transactionId)) {
          throw StateError('Tradebook contains a duplicate or empty transaction ID: ${transactionId}');
        }
        if (side != 'BUY' && side != 'SELL') throw ArgumentError('Unsupported trade side for ${symbol}.');
        _validateTrade(quantity, price, charges);
        if (symbol.isEmpty || exchange.isEmpty) throw ArgumentError('Trade symbol and exchange are required.');
        if (trade['executed_at'] is! DateTime) {
          throw ArgumentError('Trade execution date is missing or invalid for ${symbol}.');
        }
        final key = '${exchange}::${symbol}';
        final current = replayedQuantities[key] ?? 0;
        final currentAverage = replayedAverageCosts[key] ?? 0.0;
        if (side == 'SELL' && current < quantity) {
          throw StateError('Imported SELL of ${quantity} ${symbol} exceeds available imported quantity ${current}.');
        }
        final nextQuantity = side == 'BUY' ? current + quantity : current - quantity;
        replayedQuantities[key] = nextQuantity;
        replayedAverageCosts[key] = side == 'BUY'
            ? (current * currentAverage + quantity * price + charges) / nextQuantity
            : (nextQuantity == 0 ? 0.0 : currentAverage);
      }

      // Do not trust a separately supplied position summary unless it agrees
      // with the net quantities replayed from every fill in this transaction.
      final seenPositionKeys = <String>{};
      for (final row in positions) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final rawQuantity = row['quantity'] as num;
        final averageCost = (row['average_cost'] as num).toDouble();
        if (!rawQuantity.isFinite || rawQuantity.toDouble() != rawQuantity.toInt().toDouble()) {
          throw ArgumentError('Reconciled position quantities must be finite whole shares.');
        }
        final quantity = rawQuantity.toInt();
        final key = '${exchange}::${symbol}';
        if (symbol.isEmpty || exchange.isEmpty || quantity < 0 ||
            !averageCost.isFinite || averageCost < 0 || !seenPositionKeys.add(key)) {
          throw ArgumentError('Invalid or duplicate reconciled position for ${symbol}.');
        }
        if (quantity != (replayedQuantities[key] ?? 0)) {
          throw StateError('Reconciled quantity for ${exchange}:${symbol} does not match the imported trade history.');
        }
        final expectedAverage = replayedAverageCosts[key] ?? 0.0;
        if ((averageCost - expectedAverage).abs() > 0.01) {
          throw StateError('Reconciled average cost for ${exchange}:${symbol} does not match the imported trade history.');
        }
      }
      for (final entry in replayedQuantities.entries) {
        if (entry.value > 0 && !seenPositionKeys.contains(entry.key)) {
          throw StateError('Open position ${entry.key} is missing from the reconciled position summary.');
        }
      }

      // A full tradebook rebuild must not orphan manually recorded rebalance
      // fills. Match every such fill to its broker trade reference and verify
      // the execution identity before replacing transaction IDs.
      final trackedFills = await txn.rawQuery(
        '''SELECT f.* FROM rebalance_plan_fills f
           INNER JOIN rebalance_plans p ON p.id = f.plan_id
           WHERE p.basket_id = ?''',
        [basketId],
      );
      final reconciledFillTransactions = RebalanceFillReconciler.reconcile(
        trackedFills: trackedFills,
        trades: trades,
      );
      await txn.delete('ledger_transactions', where: 'basket_id = ?', whereArgs: [basketId]);
      await txn.delete('basket_holdings', where: 'basket_id = ?', whereArgs: [basketId]);
      for (final entry in reconciledFillTransactions.entries) {
        await txn.update('rebalance_plan_fills',
            {'transaction_id': entry.value},
            where: 'transaction_id = ?', whereArgs: [entry.key]);
      }
      for (final trade in trades) {
        final sourceId = (trade['source_trade_id'] as String).trim();
        final transactionId = trade['transaction_id'] as String;
        final symbol = (trade['symbol'] as String).trim().toUpperCase();
        final exchange = ((trade['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final side = (trade['side'] as String).trim().toUpperCase();
        final quantity = (trade['quantity'] as num).toInt();
        final price = (trade['price'] as num).toDouble();
        final charges = ((trade['charges'] as num?) ?? 0).toDouble();
        final existing = await txn.query('ledger_transactions', where: 'source_trade_id = ?', whereArgs: [sourceId]);
        if (existing.isNotEmpty) throw StateError('Trade reference already exists in another ledger entry: ${sourceId}');
        await txn.insert('securities', {
          'symbol': symbol, 'exchange': exchange,
          'company_name': trade['company_name'] ?? symbol, 'isin': trade['isin'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        final allocation = await _allocation(txn, basketId, [symbol, exchange]);
        if (side == 'SELL' && allocation.quantity < quantity) {
          throw StateError('Imported SELL of ${quantity} ${symbol} exceeds available imported quantity ${allocation.quantity}.');
        }
        final nextQuantity = side == 'BUY' ? allocation.quantity + quantity : allocation.quantity - quantity;
        final nextAverage = side == 'BUY'
            ? (allocation.quantity * allocation.averageCost + quantity * price + charges) / nextQuantity
            : allocation.averageCost;
        await txn.insert('basket_holdings', {
          'basket_id': basketId, 'symbol': symbol, 'exchange': exchange,
          'quantity': nextQuantity, 'average_cost': nextQuantity == 0 ? 0.0 : nextAverage,
          'excluded_from_target': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('ledger_transactions', {
          'id': transactionId, 'source_trade_id': sourceId, 'basket_id': basketId,
          'symbol': symbol, 'exchange': exchange, 'side': side, 'quantity': quantity,
          'price': price, 'charges': charges,
          'executed_at': (trade['executed_at'] as DateTime).toUtc().toIso8601String(),
          'source': 'TRADEBOOK_IMPORT',
        });
      }
      for (final row in positions) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final quantity = (row['quantity'] as num).toInt();
        final averageCost = (row['average_cost'] as num).toDouble();
        if (symbol.isEmpty || quantity < 0 || !averageCost.isFinite || averageCost < 0) {
          throw ArgumentError('Invalid reconciled position for ${symbol}.');
        }
        await txn.insert('securities', {
          'symbol': symbol, 'exchange': exchange,
          'company_name': row['company_name'] ?? symbol, 'isin': row['isin'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.insert('basket_holdings', {
          'basket_id': basketId, 'symbol': symbol, 'exchange': exchange,
          'quantity': quantity, 'average_cost': quantity == 0 ? 0.0 : averageCost,
          'excluded_from_target': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return trades.length;
    });
  }

  /// Clears only the selected basket's holdings and transaction history
  /// before replacing them with a complete broker tradebook.
  Future<void> resetBasketForTradebookImport(String basketId) async {
    final db = await database;
    await db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      final trackedFills = await txn.rawQuery(
        '''SELECT f.source_trade_id
           FROM rebalance_plan_fills f
           INNER JOIN rebalance_plans p ON p.id = f.plan_id
           WHERE p.basket_id = ?
           LIMIT 1''',
        [basketId],
      );
      if (trackedFills.isNotEmpty) {
        throw StateError(
          'This basket has broker-confirmed rebalance fills. Use the full tradebook reconciliation flow so execution history can be matched and relinked safely.',
        );
      }
      await txn.delete('ledger_transactions',
          where: 'basket_id = ?', whereArgs: [basketId]);
      await txn.delete('basket_holdings',
          where: 'basket_id = ?', whereArgs: [basketId]);
    });
  }

  /// Sets selected-basket quantities and average costs to the net positions
  /// calculated from a complete uploaded tradebook. Symbols absent from the
  /// file are left untouched; negative net positions are rejected.
  Future<void> reconcileBasketPositions({
    required String basketId,
    required List<Map<String, Object?>> positions,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      for (final row in positions) {
        final symbol = (row['symbol'] as String).trim().toUpperCase();
        final exchange = ((row['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final quantity = (row['quantity'] as num).toInt();
        final averageCost = (row['average_cost'] as num).toDouble();
        final companyName = (row['company_name'] as String?) ?? symbol;
        if (symbol.isEmpty || quantity < 0 ||
            !averageCost.isFinite || averageCost < 0) {
          throw ArgumentError('Invalid reconciled position for $symbol.');
        }
        await txn.insert('securities', {
          'symbol': symbol,
          'exchange': exchange,
          'company_name': companyName,
          'isin': row['isin'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.insert('basket_holdings', {
          'basket_id': basketId,
          'symbol': symbol,
          'exchange': exchange,
          'quantity': quantity,
          'average_cost': quantity == 0 ? 0.0 : averageCost,
          'excluded_from_target': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  /// Exports the SQLite ledger file for an app-level backup envelope.
  Future<Uint8List> exportDatabaseBytes() async {
    final db = await database;
    await db.execute('PRAGMA wal_checkpoint(FULL)');
    return File(db.path).readAsBytes();
  }

  /// Replaces the local ledger database with a previously exported database.
  Future<void> restoreDatabaseBytes(Uint8List bytes) async {
    final db = await database;
    final databasePath = db.path;
    final temporaryPath = '$databasePath.restore.tmp';
    final temporaryFile = File(temporaryPath);
    if (await temporaryFile.exists()) await temporaryFile.delete();
    await temporaryFile.writeAsBytes(bytes, flush: true);

    // Validate the incoming SQLite file before touching the current database.
    Database? candidate;
    try {
      candidate = await openDatabase(temporaryPath, readOnly: true);
      final versionRows = await candidate.rawQuery('PRAGMA user_version');
      final backupVersion = versionRows.isEmpty
          ? 0
          : (versionRows.first.values.first as num).toInt();
      if (backupVersion < 1 || backupVersion > 5) {
        throw FormatException('Unsupported BasktIQ database version: $backupVersion.');
      }
      final integrity = await candidate.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Backup database failed SQLite integrity validation.');
      }
      await candidate.execute('PRAGMA foreign_keys = ON');
      final foreignKeyViolations =
          await candidate.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyViolations.isNotEmpty) {
        throw const FormatException('Backup database contains broken foreign-key references.');
      }
      final tables = await candidate.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'");
      final names = tables.map((row) => row['name']).toSet();
      final requiredTables = <String>{
        'baskets',
        'ledger_transactions',
        'basket_holdings',
        'securities',
        'wallet_entries',
        if (backupVersion >= 2) 'basket_targets',
        if (backupVersion >= 3) 'rebalance_plan_lines',
        if (backupVersion >= 4) 'rebalance_plan_fills',
        if (backupVersion >= 5) 'cash_reservations',
      };
      if (!names.containsAll(requiredTables)) {
        throw const FormatException('Backup database is missing required BasktIQ tables for its schema version.');
      }
    } catch (_) {
      if (candidate != null) await candidate.close();
      if (await temporaryFile.exists()) await temporaryFile.delete();
      rethrow;
    }
    await candidate!.close();

    await db.execute('PRAGMA wal_checkpoint(FULL)');
    await db.close();
    _database = null;
    final wal = File('$databasePath-wal');
    final shm = File('$databasePath-shm');
    if (await wal.exists()) await wal.delete();
    if (await shm.exists()) await shm.delete();

    // Keep the current database until the validated replacement is in place.
    // If the final rename fails, put the original database back.
    final previousPath = '$databasePath.pre-restore-${DateTime.now().microsecondsSinceEpoch}';
    final previousFile = File(previousPath);
    final currentFile = File(databasePath);
    var movedCurrent = false;
    try {
      if (await currentFile.exists()) {
        await currentFile.rename(previousPath);
        movedCurrent = true;
      }
      await temporaryFile.rename(databasePath);
    } catch (_) {
      if (movedCurrent && !await currentFile.exists() && await previousFile.exists()) {
        await previousFile.rename(databasePath);
      }
      await database;
      rethrow;
    }
    await database;
    if (await previousFile.exists()) await previousFile.delete();
  }

  Future<List<Map<String, Object?>>> basketTransactions(String basketId) async {
    final db = await database;
    return db.query('ledger_transactions',
        where: 'basket_id = ?',
        whereArgs: [basketId],
        orderBy: 'executed_at ASC, id ASC');
  }

  /// Adds shares already owned before BasktIQ was installed.
  /// This establishes quantity and cost basis but does not fabricate a wallet
  /// cash movement.
  Future<void> recordOpeningHolding({
    required String basketId,
    required String symbol,
    required String exchange,
    required String companyName,
    required int quantity,
    required double averageCost,
    required DateTime acquiredAt,
    String? isin,
  }) async {
    if (quantity <= 0 || !averageCost.isFinite || averageCost < 0) {
      throw ArgumentError('Opening quantity and cost must be valid.');
    }
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('securities', {
        'symbol': symbol.toUpperCase(),
        'exchange': exchange.toUpperCase(),
        'isin': isin,
        'company_name': companyName,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

      final allocation = await txn.query(
        'basket_holdings',
        where: 'basket_id = ? AND symbol = ? AND exchange = ?',
        whereArgs: [basketId, symbol.toUpperCase(), exchange.toUpperCase()],
      );
      final oldQty = allocation.isEmpty ? 0 : allocation.first['quantity'] as int;
      final oldCost = allocation.isEmpty
          ? 0.0
          : (allocation.first['average_cost'] as num).toDouble();
      final nextQty = oldQty + quantity;
      final nextAverage =
          nextQty == 0 ? 0.0 : ((oldQty * oldCost) + quantity * averageCost) / nextQty;
      await txn.insert(
        'basket_holdings',
        {
          'basket_id': basketId,
          'symbol': symbol.toUpperCase(),
          'exchange': exchange.toUpperCase(),
          'quantity': nextQty,
          'average_cost': nextAverage,
          'excluded_from_target': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert('ledger_transactions', {
        'id': 'OPEN-${basketId}-${symbol.toUpperCase()}-${acquiredAt.microsecondsSinceEpoch}',
        'basket_id': basketId,
        'symbol': symbol.toUpperCase(),
        'exchange': exchange.toUpperCase(),
        'side': 'OPENING',
        'quantity': quantity,
        'price': averageCost,
        'charges': 0,
        'executed_at': acquiredAt.toUtc().toIso8601String(),
        'source': 'OPENING_BALANCE',
      });
      await _assertAllocationInvariant(txn, symbol.toUpperCase(), exchange.toUpperCase());
    });
  }

  /// Records an executed BUY. It is idempotent by sourceTradeId.
  Future<void> recordBuy({
    required String transactionId,
    required String sourceTradeId,
    required String basketId,
    required String symbol,
    required String exchange,
    required int quantity,
    required double price,
    required double charges,
    required DateTime executedAt,
    String? planId,
  }) async {
    _validateTrade(quantity, price, charges);
    final normalizedSymbol = symbol.trim().toUpperCase();
    final normalizedExchange = exchange.trim().toUpperCase();
    if (normalizedSymbol.isEmpty || normalizedExchange.isEmpty) {
      throw ArgumentError('A valid symbol and exchange are required.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final duplicate = await txn.query(
        'ledger_transactions',
        where: 'source_trade_id = ?',
        whereArgs: [sourceTradeId],
      );
      if (duplicate.isNotEmpty) return;
      await _requireBasket(txn, basketId);
      await _requireSecurity(txn, normalizedSymbol, normalizedExchange);
      final executedCost = quantity * price + charges;
      await _assertCashAvailable(txn, executedCost, planId: planId);
      final key = [normalizedSymbol, normalizedExchange];
      final allocation = await _allocation(txn, basketId, key);
      final nextQty = allocation.quantity + quantity;
      // Include buy-side charges in the weighted-average cost basis.
      // This is aggregate average-cost accounting, not FIFO lot accounting.
      final average = nextQty == 0
          ? 0.0
          : ((allocation.quantity * allocation.averageCost) +
                  (quantity * price) +
                  charges) /
              nextQty;
      await txn.insert('basket_holdings', {
        'basket_id': basketId,
        'symbol': key[0],
        'exchange': key[1],
        'quantity': nextQty,
        'average_cost': average,
        'excluded_from_target': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('ledger_transactions', {
        'id': transactionId,
        'source_trade_id': sourceTradeId,
        'basket_id': basketId,
        'symbol': key[0],
        'exchange': key[1],
        'side': 'BUY',
        'quantity': quantity,
        'price': price,
        'charges': charges,
        'executed_at': executedAt.toUtc().toIso8601String(),
        'source': 'TRADEBOOK',
      });
      await txn.insert('wallet_entries', {
        'id': 'CASH-$transactionId',
        'source_trade_id': sourceTradeId,
        'entry_type': 'BUY',
        'amount': -(quantity * price + charges),
        'effective_at': executedAt.toUtc().toIso8601String(),
        'note': 'Executed buy $key',
      });
      if (planId != null) {
        final reservation = await txn.query('cash_reservations',
            where: 'plan_id = ?', whereArgs: [planId]);
        if (reservation.isEmpty) {
          throw StateError('Unknown cash reservation: $planId');
        }
        final remaining =
            (reservation.first['remaining_amount'] as num).toDouble();
        if (executedCost > remaining + 0.000001) {
          throw StateError('Buy fill exceeds the plan cash reservation.');
        }
        await txn.update('cash_reservations',
            {'remaining_amount': (remaining - executedCost).clamp(0.0, remaining)},
            where: 'plan_id = ?', whereArgs: [planId]);
        await txn.update('rebalance_plans', {'status': 'PARTIAL'},
            where: 'id = ?', whereArgs: [planId]);
      }
      await _assertAllocationInvariant(txn, key[0], key[1]);
    });
  }

  /// Records an executed SELL against one basket's independent holdings.
  Future<void> recordSell({
    required String transactionId,
    required String sourceTradeId,
    required String basketId,
    required String symbol,
    required String exchange,
    required int quantity,
    required double price,
    required double charges,
    required DateTime executedAt,
  }) async {
    _validateTrade(quantity, price, charges);
    final normalizedSymbol = symbol.trim().toUpperCase();
    final normalizedExchange = exchange.trim().toUpperCase();
    if (normalizedSymbol.isEmpty || normalizedExchange.isEmpty) {
      throw ArgumentError('A valid symbol and exchange are required.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final duplicate = await txn.query(
        'ledger_transactions',
        where: 'source_trade_id = ?',
        whereArgs: [sourceTradeId],
      );
      if (duplicate.isNotEmpty) return;
      await _requireBasket(txn, basketId);
      await _requireSecurity(txn, normalizedSymbol, normalizedExchange);
      final key = [normalizedSymbol, normalizedExchange];
      final allocation = await _allocation(txn, basketId, key);
      if (allocation.quantity < quantity) {
        throw StateError(
          'Basket $basketId has only ${allocation.quantity} shares of ${key[0]}; cannot sell $quantity.',
        );
      }
      final remainingQuantity = allocation.quantity - quantity;
      await txn.update(
        'basket_holdings',
        {
          'quantity': remainingQuantity,
          // A fully closed position must not retain a stale average cost.
          if (remainingQuantity == 0) 'average_cost': 0.0,
        },
        where: 'basket_id = ? AND symbol = ? AND exchange = ?',
        whereArgs: [basketId, key[0], key[1]],
      );
      await txn.insert('ledger_transactions', {
        'id': transactionId,
        'source_trade_id': sourceTradeId,
        'basket_id': basketId,
        'symbol': key[0],
        'exchange': key[1],
        'side': 'SELL',
        'quantity': quantity,
        'price': price,
        'charges': charges,
        'executed_at': executedAt.toUtc().toIso8601String(),
        'source': 'TRADEBOOK',
      });
      await txn.insert('wallet_entries', {
        'id': 'CASH-$transactionId',
        'source_trade_id': sourceTradeId,
        'entry_type': 'SELL',
        'amount': quantity * price - charges,
        'effective_at': executedAt.toUtc().toIso8601String(),
        'note': 'Executed sell ${key[0]}',
      });
      await _assertAllocationInvariant(txn, key[0], key[1]);
    });
  }

  /// Records a broker-confirmed fill against a saved proposal; this never
  /// places an order. The fill, holding, cash movement and plan status commit
  /// atomically. Repeated broker references are idempotent.
  Future<bool> recordRebalanceFill({
    required String transactionId,
    required String sourceTradeId,
    required String planId,
    required String symbol,
    required String exchange,
    required String side,
    required int quantity,
    required double price,
    required double charges,
    required DateTime executedAt,
  }) async {
    _validateTrade(quantity, price, charges);
    final normalizedSymbol = symbol.trim().toUpperCase();
    final normalizedExchange = exchange.trim().toUpperCase();
    final normalizedSide = side.trim().toUpperCase();
    final reference = sourceTradeId.trim();
    if (transactionId.trim().isEmpty || reference.isEmpty ||
        normalizedSymbol.isEmpty || normalizedExchange.isEmpty ||
        (normalizedSide != 'BUY' && normalizedSide != 'SELL')) {
      throw ArgumentError('A valid fill reference, security and BUY/SELL side are required.');
    }
    final db = await database;
    return db.transaction((txn) async {
      final duplicate = await txn.query('rebalance_plan_fills',
          where: 'source_trade_id = ?', whereArgs: [reference]);
      if (duplicate.isNotEmpty) {
        final prior = duplicate.single;
        final same = prior['transaction_id'] == transactionId.trim() &&
            prior['plan_id'] == planId &&
            prior['symbol'] == normalizedSymbol &&
            prior['exchange'] == normalizedExchange &&
            prior['side'] == normalizedSide &&
            prior['quantity'] == quantity &&
            ((prior['price'] as num).toDouble() - price).abs() < 0.000001 &&
            ((prior['charges'] as num).toDouble() - charges).abs() < 0.000001 &&
            prior['executed_at'] == executedAt.toUtc().toIso8601String();
        if (!same) throw StateError('This broker fill reference is already used for different details.');
        return false;
      }
      final plans = await txn.query('rebalance_plans', where: 'id = ?', whereArgs: [planId]);
      if (plans.isEmpty) throw StateError('Unknown rebalance proposal: $planId');
      final plan = plans.single;
      if (!['PROPOSED', 'APPROVED', 'PARTIAL'].contains(plan['status'])) {
        throw StateError('This proposal is no longer accepting fills (${plan['status']}).');
      }
      final lines = await txn.query('rebalance_plan_lines',
          where: 'plan_id = ? AND symbol = ? AND exchange = ?',
          whereArgs: [planId, normalizedSymbol, normalizedExchange]);
      if (lines.isEmpty) throw StateError('Security is not part of this proposal.');
      final line = lines.single;
      final allowed = (line[normalizedSide == 'BUY' ? 'proposed_buy' : 'proposed_sell'] as num).toInt();
      final priorRows = await txn.rawQuery(
        '''SELECT COALESCE(SUM(quantity), 0) AS filled
           FROM rebalance_plan_fills
           WHERE plan_id = ? AND symbol = ? AND exchange = ? AND side = ?''',
        [planId, normalizedSymbol, normalizedExchange, normalizedSide],
      );
      final alreadyFilled = (priorRows.first['filled'] as num).toInt();
      if (alreadyFilled + quantity > allowed) {
        throw StateError('Fill exceeds remaining proposed ${normalizedSide.toLowerCase()} quantity (${allowed - alreadyFilled} shares remain).');
      }
      final basketId = plan['basket_id'] as String;
      await _requireBasket(txn, basketId);
      await _requireSecurity(txn, normalizedSymbol, normalizedExchange);
      final key = [normalizedSymbol, normalizedExchange];
      final allocation = await _allocation(txn, basketId, key);
      if (normalizedSide == 'SELL' && allocation.quantity < quantity) {
        throw StateError('Basket has only ${allocation.quantity} shares available to sell.');
      }
      final nextQuantity = normalizedSide == 'BUY'
          ? allocation.quantity + quantity : allocation.quantity - quantity;
      final nextAverage = normalizedSide == 'BUY'
          ? ((allocation.quantity * allocation.averageCost) + quantity * price + charges) / nextQuantity
          : allocation.averageCost;
      await txn.insert('basket_holdings', {
        'basket_id': basketId, 'symbol': key[0], 'exchange': key[1],
        'quantity': nextQuantity,
        'average_cost': nextQuantity == 0 ? 0.0 : nextAverage,
        'excluded_from_target': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final timestamp = executedAt.toUtc().toIso8601String();
      await txn.insert('rebalance_plan_fills', {
        'transaction_id': transactionId.trim(), 'source_trade_id': reference,
        'plan_id': planId, 'symbol': key[0], 'exchange': key[1],
        'side': normalizedSide, 'quantity': quantity, 'price': price,
        'charges': charges, 'executed_at': timestamp,
      });
      await txn.insert('ledger_transactions', {
        'id': transactionId.trim(), 'source_trade_id': reference,
        'basket_id': basketId, 'symbol': key[0], 'exchange': key[1],
        'side': normalizedSide, 'quantity': quantity, 'price': price,
        'charges': charges, 'executed_at': timestamp, 'source': 'REBALANCE_FILL',
      });
      final cashAmount = normalizedSide == 'BUY'
          ? -(quantity * price + charges) : quantity * price - charges;
      await txn.insert('wallet_entries', {
        'id': 'CASH-${transactionId.trim()}',
        'source_trade_id': reference, 'entry_type': normalizedSide,
        'amount': cashAmount, 'effective_at': timestamp,
        'note': 'Broker-confirmed rebalance fill $planId',
      });
      var complete = true;
      final allLines = await txn.query('rebalance_plan_lines', where: 'plan_id = ?', whereArgs: [planId]);
      for (final candidate in allLines) {
        for (final fillSide in ['BUY', 'SELL']) {
          final expected = (candidate[fillSide == 'BUY' ? 'proposed_buy' : 'proposed_sell'] as num).toInt();
          final sumRows = await txn.rawQuery(
            '''SELECT COALESCE(SUM(quantity), 0) AS filled
               FROM rebalance_plan_fills
               WHERE plan_id = ? AND symbol = ? AND exchange = ? AND side = ?''',
            [planId, candidate['symbol'], candidate['exchange'], fillSide],
          );
          if ((sumRows.first['filled'] as num).toInt() != expected) complete = false;
        }
      }
      await txn.update('rebalance_plans',
          {'status': complete ? 'EXECUTED' : 'PARTIAL'},
          where: 'id = ?', whereArgs: [planId]);
      await _assertAllocationInvariant(txn, key[0], key[1]);
      return true;
    });
  }

  Future<List<Map<String, Object?>>> rebalancePlanFills(String planId) async {
    final db = await database;
    return db.query('rebalance_plan_fills',
        where: 'plan_id = ?', whereArgs: [planId],
        orderBy: 'executed_at, transaction_id');
  }

  /// Cancels the unfilled remainder of a plan without reversing real fills.
  /// Previously recorded transactions, holdings and cash entries are retained.
  Future<bool> cancelRebalancePlan(String planId) async {
    final normalizedId = planId.trim();
    if (normalizedId.isEmpty) throw ArgumentError('A plan reference is required.');
    final db = await database;
    return db.transaction((txn) async {
      final plans = await txn.query('rebalance_plans',
          where: 'id = ?', whereArgs: [normalizedId]);
      if (plans.isEmpty) throw StateError('Unknown rebalance proposal: $normalizedId');
      final status = plans.single['status'] as String;
      if (!['PROPOSED', 'APPROVED', 'PARTIAL'].contains(status)) return false;
      await txn.update('rebalance_plans', {'status': 'CANCELLED'},
          where: 'id = ?', whereArgs: [normalizedId]);
      // A legacy reserved plan may coexist with the newer saved-proposal flow.
      // Release only its remaining reservation; never touch executed fills.
      await txn.update('cash_reservations', {'remaining_amount': 0},
          where: 'plan_id = ?', whereArgs: [normalizedId]);
      return true;
    });
  }

  /// Reassigns shares between independent basket ledgers. The transfer is
  /// non-market and does not change shared wallet cash or create P&L.
  Future<void> transferAllocation({
    required String transferId,
    required String fromBasketId,
    required String toBasketId,
    required String symbol,
    required String exchange,
    required int quantity,
    required DateTime transferredAt,
  }) async {
    final reference = transferId.trim();
    final normalizedSymbol = symbol.trim().toUpperCase();
    final normalizedExchange = exchange.trim().toUpperCase();
    if (reference.isEmpty || normalizedSymbol.isEmpty ||
        normalizedExchange.isEmpty || quantity <= 0 ||
        fromBasketId == toBasketId) {
      throw ArgumentError('A valid positive transfer between different baskets is required.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final existingOut = await txn.query('ledger_transactions',
          where: 'id = ?', whereArgs: ['$reference-OUT']);
      final existingIn = await txn.query('ledger_transactions',
          where: 'id = ?', whereArgs: ['$reference-IN']);
      if (existingOut.isNotEmpty || existingIn.isNotEmpty) {
        if (existingOut.length != 1 || existingIn.length != 1) {
          throw StateError('An incomplete transfer with this reference already exists.');
        }
        final out = existingOut.single;
        final incoming = existingIn.single;
        final matches = out['basket_id'] == fromBasketId &&
            incoming['basket_id'] == toBasketId &&
            out['symbol'] == normalizedSymbol &&
            incoming['symbol'] == normalizedSymbol &&
            out['exchange'] == normalizedExchange &&
            incoming['exchange'] == normalizedExchange &&
            (out['quantity'] as num).toInt() == quantity &&
            (incoming['quantity'] as num).toInt() == quantity &&
            out['executed_at'] == incoming['executed_at'] &&
            out['side'] == 'TRANSFER_OUT' &&
            incoming['side'] == 'TRANSFER_IN';
        if (!matches) {
          throw StateError('This transfer reference is already used for different transfer details.');
        }
        return;
      }
      await _requireBasket(txn, fromBasketId);
      await _requireBasket(txn, toBasketId);
      await _requireSecurity(txn, normalizedSymbol, normalizedExchange);
      final key = [normalizedSymbol, normalizedExchange];
      final from = await _allocation(txn, fromBasketId, key);
      final to = await _allocation(txn, toBasketId, key);
      if (from.quantity < quantity) {
        throw StateError('Source basket does not own enough shares to transfer.');
      }
      final combinedCost = from.averageCost;
      final newToQty = to.quantity + quantity;
      final newToAverage = newToQty == 0
          ? 0.0
          : ((to.quantity * to.averageCost) + quantity * combinedCost) / newToQty;
      await txn.update('basket_holdings', {
        'quantity': from.quantity - quantity,
        // A fully transferred holding must not retain a stale cost basis.
        // It is harmless to the weighted-average formula at quantity zero,
        // but clearing it keeps the stored position internally consistent.
        if (from.quantity == quantity) 'average_cost': 0.0,
      }, where: 'basket_id = ? AND symbol = ? AND exchange = ?',
          whereArgs: [fromBasketId, key[0], key[1]]);
      await txn.insert('basket_holdings', {
        'basket_id': toBasketId,
        'symbol': key[0],
        'exchange': key[1],
        'quantity': newToQty,
        'average_cost': newToAverage,
        'excluded_from_target': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('ledger_transactions', {
        'id': '$reference-OUT',
        'basket_id': fromBasketId,
        'symbol': key[0],
        'exchange': key[1],
        'side': 'TRANSFER_OUT',
        'quantity': quantity,
        'price': combinedCost,
        'charges': 0,
        'executed_at': transferredAt.toUtc().toIso8601String(),
        'source': 'INTERNAL_TRANSFER',
      });
      await txn.insert('ledger_transactions', {
        'id': '$reference-IN',
        'basket_id': toBasketId,
        'symbol': key[0],
        'exchange': key[1],
        'side': 'TRANSFER_IN',
        'quantity': quantity,
        'price': combinedCost,
        'charges': 0,
        'executed_at': transferredAt.toUtc().toIso8601String(),
        'source': 'INTERNAL_TRANSFER',
      });
      await _assertAllocationInvariant(txn, key[0], key[1]);
    });
  }

  /// Adds or withdraws money from the single shared cash wallet.
  /// The external reference makes bank/broker imports idempotent.
  Future<void> recordCashMovement({
    required String entryId,
    required String externalReference,
    required double amount,
    required DateTime effectiveAt,
    required String note,
  }) async {
    if (!amount.isFinite || amount == 0 || externalReference.trim().isEmpty) {
      throw ArgumentError('Cash movement amount and reference must be valid.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final duplicate = await txn.query(
        'wallet_entries',
        where: 'source_trade_id = ?',
        whereArgs: [externalReference],
      );
      if (duplicate.isNotEmpty) return;
      if (amount < 0) {
        final now = DateTime.now().toUtc().toIso8601String();
        final walletRows = await txn.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) AS balance FROM wallet_entries',
        );
        final balance = (walletRows.first['balance'] as num).toDouble();
        final reservedRows = await txn.rawQuery(
          '''SELECT COALESCE(SUM(cr.remaining_amount), 0) AS reserved
             FROM cash_reservations cr
             JOIN rebalance_plans rp ON rp.id = cr.plan_id
             WHERE rp.status IN ('PROPOSED','APPROVED','PARTIAL')
               AND (rp.expires_at IS NULL OR rp.expires_at > ?)''',
          [now],
        );
        final reserved = (reservedRows.first['reserved'] as num).toDouble();
        if (-amount > balance - reserved + 0.000001) {
          throw StateError('Withdrawal exceeds unreserved shared cash.');
        }
      }
      await txn.insert('wallet_entries', {
        'id': entryId,
        'source_trade_id': externalReference,
        'entry_type': amount > 0 ? 'DEPOSIT' : 'WITHDRAWAL',
        'amount': amount,
        'effective_at': effectiveAt.toUtc().toIso8601String(),
        'note': note,
      });
    });
  }

  /// Persists a rebalance proposal as an immutable reference snapshot.
  /// Saving it never posts trades or changes holdings or wallet cash.
  Future<void> saveRebalanceProposal({
    required String planId,
    required String basketId,
    required String mode,
    required double startingHoldingsValue,
    required double additionalCash,
    required double sellProceeds,
    required double buyValue,
    required double cashRemaining,
    required DateTime createdAt,
    required List<Map<String, Object?>> lines,
  }) async {
    final normalizedMode = mode.trim().toLowerCase();
    if (planId.trim().isEmpty ||
        (normalizedMode != 'full' && normalizedMode != 'buy-only') ||
        ![
          startingHoldingsValue,
          additionalCash,
          sellProceeds,
          buyValue,
          cashRemaining,
        ].every((value) => value.isFinite && value >= 0) ||
        lines.isEmpty) {
      throw ArgumentError('A valid rebalance proposal is required.');
    }
    final seen = <String>{};
    for (final line in lines) {
      final symbol = (line['symbol'] as String).trim().toUpperCase();
      final exchange = ((line['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
      final key = '$exchange::$symbol';
      final price = (line['reference_price'] as num).toDouble();
      final current = line['current_quantity'] as int;
      final buy = line['proposed_buy'] as int;
      final sell = line['proposed_sell'] as int;
      final projected = line['projected_quantity'] as int;
      final weight = (line['target_weight'] as num).toDouble();
      final targetValue = (line['target_value'] as num).toDouble();
      final projectedValue = (line['projected_value'] as num).toDouble();
      final companyName = (line['company_name'] as String? ?? symbol).trim();
      if (symbol.isEmpty || companyName.isEmpty ||
          (exchange != 'NSE' && exchange != 'BSE') ||
          !seen.add(key) || !price.isFinite || price <= 0 ||
          !weight.isFinite || weight < 0 || weight > 100 ||
          !targetValue.isFinite || targetValue < 0 ||
          !projectedValue.isFinite || projectedValue < 0 ||
          current < 0 || buy < 0 || sell < 0 || projected < 0 ||
          (normalizedMode == 'buy-only' && sell != 0) ||
          (buy > 0 && sell > 0) ||
          projected != current + buy - sell ||
          (projectedValue - projected * price).abs() > 0.05) {
        throw ArgumentError('Invalid or duplicate rebalance line: $key.');
      }
    }
    final db = await database;
    await db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      // Reject a proposal if holdings changed after its calculation preview.
      for (final line in lines) {
        final symbol = (line['symbol'] as String).trim().toUpperCase();
        final exchange = ((line['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        final actual = await _allocation(txn, basketId, [symbol, exchange]);
        if (actual.quantity != (line['current_quantity'] as int)) {
          throw StateError('Holdings for $exchange:$symbol changed after this proposal was calculated. Recalculate before saving.');
        }
      }
      await txn.insert('rebalance_plans', {
        'id': planId.trim(),
        'basket_id': basketId,
        'status': 'PROPOSED',
        'expires_at': null,
        'created_at': createdAt.toUtc().toIso8601String(),
        'mode': normalizedMode,
        'starting_holdings_value': startingHoldingsValue,
        'additional_cash': additionalCash,
        'sell_proceeds': sellProceeds,
        'buy_value': buyValue,
        'cash_remaining': cashRemaining,
      });
      for (final line in lines) {
        final symbol = (line['symbol'] as String).trim().toUpperCase();
        final exchange = ((line['exchange'] as String?) ?? 'NSE').trim().toUpperCase();
        await _requireSecurity(txn, symbol, exchange);
        await txn.insert('rebalance_plan_lines', {
          'plan_id': planId.trim(),
          'symbol': symbol,
          'exchange': exchange,
          'company_name': (line['company_name'] as String?) ?? symbol,
          'target_weight': (line['target_weight'] as num).toDouble(),
          'reference_price': (line['reference_price'] as num).toDouble(),
          'current_quantity': line['current_quantity'],
          'target_value': line['target_value'],
          'proposed_buy': line['proposed_buy'],
          'proposed_sell': line['proposed_sell'],
          'projected_quantity': line['projected_quantity'],
          'projected_value': line['projected_value'],
        });
      }
    });
  }

  Future<List<Map<String, Object?>>> rebalancePlans(String basketId) async {
    final db = await database;
    return db.query(
      'rebalance_plans',
      where: 'basket_id = ?',
      whereArgs: [basketId],
      orderBy: 'created_at DESC',
    );
  }

  Future<List<Map<String, Object?>>> rebalancePlanLines(String planId) async {
    final db = await database;
    return db.query(
      'rebalance_plan_lines',
      where: 'plan_id = ?',
      whereArgs: [planId],
      orderBy: 'exchange, symbol',
    );
  }

  /// Creates a proposed plan and reserves shared cash atomically.
  Future<void> reserveCash({
    required String planId,
    required String basketId,
    required double amount,
    required DateTime expiresAt,
  }) async {
    if (!amount.isFinite || amount <= 0 || !expiresAt.isAfter(DateTime.now())) {
      throw ArgumentError('Reservation amount and expiry must be valid.');
    }
    final db = await database;
    await db.transaction((txn) async {
      await _requireBasket(txn, basketId);
      final walletRows = await txn.rawQuery(
        'SELECT COALESCE(SUM(amount), 0) AS balance FROM wallet_entries',
      );
      final balance = (walletRows.first['balance'] as num).toDouble();
      final reservedRows = await txn.rawQuery(
        '''SELECT COALESCE(SUM(cr.remaining_amount), 0) AS reserved
           FROM cash_reservations cr
           JOIN rebalance_plans rp ON rp.id = cr.plan_id
           WHERE rp.status IN ('PROPOSED','APPROVED','PARTIAL')
             AND (rp.expires_at IS NULL OR rp.expires_at > ?)''',
        [DateTime.now().toUtc().toIso8601String()],
      );
      final reserved = (reservedRows.first['reserved'] as num).toDouble();
      if (amount > balance - reserved + 0.000001) {
        throw StateError(
          'Insufficient unreserved cash. Available: ₹' +
          (balance - reserved).toStringAsFixed(2),
        );
      }
      await txn.insert('rebalance_plans', {
        'id': planId,
        'basket_id': basketId,
        'status': 'PROPOSED',
        'expires_at': expiresAt.toUtc().toIso8601String(),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await txn.insert('cash_reservations', {
        'plan_id': planId,
        'reserved_amount': amount,
        'remaining_amount': amount,
      });
    });
  }

  /// Releases unspent reserved cash when a plan is cancelled or expires.
  Future<void> releaseCashReservation(String planId, {bool expired = false}) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('cash_reservations', {'remaining_amount': 0},
          where: 'plan_id = ?', whereArgs: [planId]);
      await txn.update(
        'rebalance_plans',
        {'status': expired ? 'EXPIRED' : 'CANCELLED'},
        where: 'id = ? AND status IN (\'PROPOSED\',\'APPROVED\',\'PARTIAL\')',
        whereArgs: [planId],
      );
    });
  }

  /// Reduces a reservation after broker-confirmed fills; no trade is placed here.
  Future<void> consumeCashReservation({
    required String planId,
    required double executedCost,
    required bool planComplete,
  }) async {
    if (!executedCost.isFinite || executedCost < 0) {
      throw ArgumentError('Executed cost must be valid.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query('cash_reservations',
          where: 'plan_id = ?', whereArgs: [planId]);
      if (rows.isEmpty) throw StateError('Unknown cash reservation: $planId');
      final remaining = (rows.first['remaining_amount'] as num).toDouble();
      if (executedCost > remaining + 0.000001) {
        throw StateError('Executed cost exceeds this plan\'s remaining reservation.');
      }
      final next = (remaining - executedCost).clamp(0.0, remaining);
      await txn.update('cash_reservations', {'remaining_amount': next},
          where: 'plan_id = ?', whereArgs: [planId]);
      await txn.update('rebalance_plans',
          {'status': planComplete ? 'EXECUTED' : 'PARTIAL'},
          where: 'id = ?', whereArgs: [planId]);
      if (planComplete) {
        await txn.update('cash_reservations', {'remaining_amount': 0},
            where: 'plan_id = ?', whereArgs: [planId]);
      }
    });
  }

  Future<double> availableSharedCash() async {
    final db = await database;
    final rows = await db.rawQuery(
      '''SELECT
        (SELECT COALESCE(SUM(amount), 0) FROM wallet_entries) -
        (SELECT COALESCE(SUM(cr.remaining_amount), 0)
         FROM cash_reservations cr
         JOIN rebalance_plans rp ON rp.id = cr.plan_id
         WHERE rp.status IN ('PROPOSED','APPROVED','PARTIAL')
           AND (rp.expires_at IS NULL OR rp.expires_at > ?))
        AS available''',
      [DateTime.now().toUtc().toIso8601String()],
    );
    return (rows.first['available'] as num).toDouble();
  }

  /// Archives a basket without deleting its ledger history or transactions.
  Future<void> archiveBasket(String basketId) async {
    final db = await database;
    await db.update(
      'baskets',
      {'archived_at': DateTime.now().toUtc().toIso8601String()},
      where: 'id = ? AND archived_at IS NULL',
      whereArgs: [basketId],
    );
  }

  Future<List<Map<String, Object?>>> listBaskets() async {
    final db = await database;
    return db.rawQuery(
      '''SELECT b.id, b.name, b.created_at, b.archived_at,
                COUNT(t.symbol) AS constituent_count,
                COALESCE(SUM(t.target_weight), 0) AS target_weight_total
         FROM baskets b
         LEFT JOIN basket_targets t
           ON t.basket_id = b.id
          AND t.target_version = (
            SELECT MAX(target_version) FROM basket_targets
            WHERE basket_id = b.id
          )
         WHERE b.archived_at IS NULL
         GROUP BY b.id, b.name, b.created_at, b.archived_at
         ORDER BY b.created_at DESC''',
    );
  }

  Future<List<Map<String, Object?>>> basketHoldings(String basketId) async {
    final db = await database;
    return db.rawQuery(
      '''SELECT h.symbol, h.exchange, h.quantity, h.average_cost,
                h.excluded_from_target, s.company_name
         FROM basket_holdings h
         JOIN securities s ON s.symbol = h.symbol AND s.exchange = h.exchange
         WHERE h.basket_id = ? AND h.quantity > 0
         ORDER BY s.company_name''',
      [basketId],
    );
  }

  Future<double> sharedWalletBalance() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS balance FROM wallet_entries',
    );
    return (rows.first['balance'] as num).toDouble();
  }

  Future<void> _assertCashAvailable(
    Transaction txn,
    double amount, {
    String? planId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final walletRows = await txn.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS balance FROM wallet_entries',
    );
    final balance = (walletRows.first['balance'] as num).toDouble();
    final reservedRows = await txn.rawQuery(
      '''SELECT COALESCE(SUM(cr.remaining_amount), 0) AS reserved
         FROM cash_reservations cr
         JOIN rebalance_plans rp ON rp.id = cr.plan_id
         WHERE rp.status IN ('PROPOSED','APPROVED','PARTIAL')
           AND (rp.expires_at IS NULL OR rp.expires_at > ?)''',
      [now],
    );
    final totalReserved = (reservedRows.first['reserved'] as num).toDouble();
    if (planId == null) {
      if (amount > balance - totalReserved + 0.000001) {
        throw StateError('Buy exceeds unreserved shared wallet cash.');
      }
      return;
    }
    final ownRows = await txn.rawQuery(
      '''SELECT cr.remaining_amount, rp.status, rp.expires_at
         FROM cash_reservations cr
         JOIN rebalance_plans rp ON rp.id = cr.plan_id
         WHERE cr.plan_id = ?''',
      [planId],
    );
    if (ownRows.isEmpty) throw StateError('Unknown cash reservation: $planId');
    final own = ownRows.first;
    final expiry = own['expires_at'] as String?;
    final active = ['PROPOSED', 'APPROVED', 'PARTIAL'].contains(own['status']) &&
        (expiry == null || expiry.compareTo(now) > 0);
    if (!active) throw StateError('Cash reservation is no longer active.');
    final ownRemaining = (own['remaining_amount'] as num).toDouble();
    final otherReservations = totalReserved - ownRemaining;
    if (amount > ownRemaining + 0.000001 ||
        amount > balance - otherReservations + 0.000001) {
      throw StateError('Buy exceeds available cash for this reservation.');
    }
  }

  Future<void> _requireBasket(Transaction txn, String basketId) async {
    final rows = await txn.query('baskets', where: 'id = ?', whereArgs: [basketId]);
    if (rows.isEmpty) throw StateError('Unknown basket: $basketId');
  }

  Future<void> _requireSecurity(
    Transaction txn,
    String symbol,
    String exchange,
  ) async {
    final rows = await txn.query(
      'securities',
      where: 'symbol = ? AND exchange = ?',
      whereArgs: [symbol.toUpperCase(), exchange.toUpperCase()],
    );
    if (rows.isEmpty) throw StateError('Unknown security: $symbol');
  }

  Future<_Allocation> _allocation(
    Transaction txn,
    String basketId,
    List<String> key,
  ) async {
    final rows = await txn.query(
      'basket_holdings',
      where: 'basket_id = ? AND symbol = ? AND exchange = ?',
      whereArgs: [basketId, ...key],
    );
    if (rows.isEmpty) return const _Allocation(0, 0);
    return _Allocation(
      rows.first['quantity'] as int,
      (rows.first['average_cost'] as num).toDouble(),
    );
  }

  Future<void> _assertAllocationInvariant(
    Transaction txn,
    String symbol,
    String exchange,
  ) async {
    final rows = await txn.query(
      'basket_holdings',
      columns: ['quantity'],
      where: 'symbol = ? AND exchange = ?',
      whereArgs: [symbol, exchange],
    );
    if (rows.any((row) => (row['quantity'] as int) < 0)) {
      throw StateError('Basket holding quantity cannot be negative.');
    }
  }

  void _validateTrade(int quantity, double price, double charges) {
    if (quantity <= 0 ||
        !price.isFinite ||
        price <= 0 ||
        !charges.isFinite ||
        charges < 0) {
      throw ArgumentError('Trade quantity, price or charges are invalid.');
    }
  }

  /// Exports a consistent SQLite snapshot after checkpointing the WAL.
  Future<Uint8List> exportDatabaseBytes() async {
    final db = await database;
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await db.close();
    _database = null;
    try {
      final root = await getDatabasesPath();
      return Uint8List.fromList(await File(p.join(root, _databaseFileName)).readAsBytes());
    } finally {
      await database;
    }
  }

  /// Validates a database image without touching the live portfolio database.
  /// Returns row counts for the restore confirmation preview.
  Future<Map<String, int>> previewDatabaseBytes(Uint8List bytes) async {
    final root = await getDatabasesPath();
    final tempPath = p.join(root, 'basktiq_preview_${DateTime.now().microsecondsSinceEpoch}.db');
    final tempFile = File(tempPath);
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      final previewDb = await openDatabase(tempPath, readOnly: true);
      try {
        final integrity = await previewDb.rawQuery('PRAGMA integrity_check');
        if (integrity.isEmpty || integrity.first.values.first != 'ok') {
          throw const FormatException('Backup database failed SQLite integrity validation.');
        }
        final tableRows = await previewDb.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'");
        final tables = tableRows.map((row) => row['name'] as String).toSet();
        const required = {'baskets', 'securities', 'basket_targets', 'basket_holdings', 'ledger_transactions', 'wallet_entries', 'rebalance_plans', 'rebalance_plan_lines', 'rebalance_plan_fills', 'cash_reservations'};
        if (!tables.containsAll(required)) {
          throw const FormatException('Backup is not a complete BasktIQ ledger database.');
        }
        final counts = <String, int>{};
        for (final table in ['baskets', 'basket_holdings', 'ledger_transactions', 'wallet_entries', 'rebalance_plans', 'rebalance_plan_fills']) {
          final rows = await previewDb.rawQuery('SELECT COUNT(*) AS count FROM $table');
          counts[table] = (rows.first['count'] as num).toInt();
        }
        return counts;
      } finally {
        await previewDb.close();
      }
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
    }
  }

  /// Replaces the local ledger only after integrity and schema validation.
  Future<void> restoreDatabaseBytes(Uint8List bytes) async {
    await previewDatabaseBytes(bytes);
    final root = await getDatabasesPath();
    final path = p.join(root, _databaseFileName);
    final tempPath = '$path.restore-${DateTime.now().microsecondsSinceEpoch}';
    final safetyPath = '$path.pre-restore';
    final tempFile = File(tempPath);
    final liveFile = File(path);
    final safetyFile = File(safetyPath);
    var replaced = false;
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      final liveDb = await database;
      await liveDb.rawQuery('PRAGMA wal_checkpoint(FULL)');
      await liveDb.close();
      _database = null;
      if (await safetyFile.exists()) await safetyFile.delete();
      if (await liveFile.exists()) await liveFile.copy(safetyPath);
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('$path$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      if (await liveFile.exists()) await liveFile.delete();
      await tempFile.rename(path);
      replaced = true;
      final restoredDb = await database;
      final integrity = await restoredDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Restored database failed SQLite integrity validation.');
      }
      if (await safetyFile.exists()) await safetyFile.delete();
    } catch (_) {
      if (replaced) {
        await _database?.close();
        _database = null;
        if (await liveFile.exists()) await liveFile.delete();
        if (await safetyFile.exists()) await safetyFile.rename(path);
      }
      rethrow;
    } finally {
      if (await tempFile.exists()) await tempFile.delete();
      await database;
    }
  }
  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}

class _Allocation {
  final int quantity;
  final double averageCost;
  const _Allocation(this.quantity, this.averageCost);
}
