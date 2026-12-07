import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Local, transactional ledger foundation for BasktIQ.
///
/// Physical shares are stored once in [physical_holdings]. Basket ownership is
/// a virtual allocation in [basket_allocations]. Wallet cash is one shared
/// ledger and is never duplicated across baskets.
class BasktIqLedger {
  BasktIqLedger._();

  static final BasktIqLedger instance = BasktIqLedger._();
  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    final root = await getDatabasesPath();
    final db = await openDatabase(
      p.join(root, 'basktiq_ledger.db'),
      version: 1,
      onCreate: _createSchema,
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
      CREATE TABLE securities (
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        isin TEXT,
        company_name TEXT NOT NULL,
        PRIMARY KEY (symbol, exchange)
      )
    ''');
    await db.execute('''
      CREATE TABLE physical_holdings (
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        quantity INTEGER NOT NULL CHECK (quantity >= 0),
        updated_at TEXT NOT NULL,
        PRIMARY KEY (symbol, exchange),
        FOREIGN KEY (symbol, exchange)
          REFERENCES securities(symbol, exchange)
      )
    ''');
    await db.execute('''
      CREATE TABLE basket_allocations (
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
        FOREIGN KEY (basket_id) REFERENCES baskets(id)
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
    await db.execute(
      'CREATE INDEX idx_allocations_security ON basket_allocations(symbol, exchange)',
    );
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
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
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

      final physical = await txn.query(
        'physical_holdings',
        where: 'symbol = ? AND exchange = ?',
        whereArgs: [symbol.toUpperCase(), exchange.toUpperCase()],
      );
      final currentPhysical = physical.isEmpty
          ? 0
          : physical.first['quantity'] as int;
      await txn.insert(
        'physical_holdings',
        {
          'symbol': symbol.toUpperCase(),
          'exchange': exchange.toUpperCase(),
          'quantity': currentPhysical + quantity,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      final allocation = await txn.query(
        'basket_allocations',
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
        'basket_allocations',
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
  }) async {
    _validateTrade(quantity, price, charges);
    final db = await database;
    await db.transaction((txn) async {
      final duplicate = await txn.query(
        'ledger_transactions',
        where: 'source_trade_id = ?',
        whereArgs: [sourceTradeId],
      );
      if (duplicate.isNotEmpty) return;
      await _requireBasket(txn, basketId);
      await _requireSecurity(txn, symbol, exchange);
      final key = [symbol.toUpperCase(), exchange.toUpperCase()];
      final physical = await _quantity(txn, 'physical_holdings', key);
      final allocation = await _allocation(txn, basketId, key);
      final nextQty = allocation.quantity + quantity;
      final average = nextQty == 0
          ? 0.0
          : ((allocation.quantity * allocation.averageCost) + quantity * price) /
              nextQty;
      await txn.insert('physical_holdings', {
        'symbol': key[0],
        'exchange': key[1],
        'quantity': physical + quantity,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('basket_allocations', {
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
      await _assertAllocationInvariant(txn, key[0], key[1]);
    });
  }

  /// Records an executed SELL against one basket's own virtual allocation.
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
    final db = await database;
    await db.transaction((txn) async {
      final duplicate = await txn.query(
        'ledger_transactions',
        where: 'source_trade_id = ?',
        whereArgs: [sourceTradeId],
      );
      if (duplicate.isNotEmpty) return;
      final key = [symbol.toUpperCase(), exchange.toUpperCase()];
      final allocation = await _allocation(txn, basketId, key);
      if (allocation.quantity < quantity) {
        throw StateError(
          'Basket $basketId has only ${allocation.quantity} shares of ${key[0]}; cannot sell $quantity.',
        );
      }
      final physical = await _quantity(txn, 'physical_holdings', key);
      if (physical < quantity) {
        throw StateError('Physical holding is lower than the requested sell.');
      }
      await txn.update(
        'basket_allocations',
        {'quantity': allocation.quantity - quantity},
        where: 'basket_id = ? AND symbol = ? AND exchange = ?',
        whereArgs: [basketId, key[0], key[1]],
      );
      await txn.update(
        'physical_holdings',
        {
          'quantity': physical - quantity,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'symbol = ? AND exchange = ?',
        whereArgs: key,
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

  /// Reassigns virtual ownership only; physical shares and wallet do not move.
  Future<void> transferAllocation({
    required String transferId,
    required String fromBasketId,
    required String toBasketId,
    required String symbol,
    required String exchange,
    required int quantity,
    required DateTime transferredAt,
  }) async {
    if (quantity <= 0 || fromBasketId == toBasketId) {
      throw ArgumentError('A positive transfer between different baskets is required.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final key = [symbol.toUpperCase(), exchange.toUpperCase()];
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
      await txn.update('basket_allocations', {
        'quantity': from.quantity - quantity,
      }, where: 'basket_id = ? AND symbol = ? AND exchange = ?',
          whereArgs: [fromBasketId, key[0], key[1]]);
      await txn.insert('basket_allocations', {
        'basket_id': toBasketId,
        'symbol': key[0],
        'exchange': key[1],
        'quantity': newToQty,
        'average_cost': newToAverage,
        'excluded_from_target': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('ledger_transactions', {
        'id': '$transferId-OUT',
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
        'id': '$transferId-IN',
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

  Future<double> sharedWalletBalance() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS balance FROM wallet_entries',
    );
    return (rows.first['balance'] as num).toDouble();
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

  Future<int> _quantity(
    Transaction txn,
    String table,
    List<String> key,
  ) async {
    final rows = await txn.query(
      table,
      columns: ['quantity'],
      where: 'symbol = ? AND exchange = ?',
      whereArgs: key,
    );
    return rows.isEmpty ? 0 : rows.first['quantity'] as int;
  }

  Future<_Allocation> _allocation(
    Transaction txn,
    String basketId,
    List<String> key,
  ) async {
    final rows = await txn.query(
      'basket_allocations',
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
    final rows = await txn.rawQuery(
      '''SELECT COALESCE(SUM(quantity), 0) AS allocated
         FROM basket_allocations WHERE symbol = ? AND exchange = ?''',
      [symbol, exchange],
    );
    final allocated = (rows.first['allocated'] as num).toInt();
    final physical = await _quantity(txn, 'physical_holdings', [symbol, exchange]);
    if (allocated > physical) {
      throw StateError('Virtual basket allocations exceed physical shares.');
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
