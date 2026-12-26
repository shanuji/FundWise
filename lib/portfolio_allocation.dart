/// Stores virtual basket allocations separately from broker-held quantities.
/// A symbol's basket allocations may never exceed its physical portfolio holding.
class PortfolioAllocationBook {
  final Map<String, Map<String, int>> _bySymbol;

  PortfolioAllocationBook({Map<String, Map<String, int>>? allocations})
      : _bySymbol = {
          for (final entry in (allocations ?? {}).entries)
            _key(entry.key): {
              for (final allocation in entry.value.entries)
                allocation.key: allocation.value,
            },
        };

  static String _key(String symbol) => symbol.trim().toUpperCase();

  Map<String, int> allocationsFor(String symbol) =>
      Map.unmodifiable(_bySymbol[_key(symbol)] ?? const <String, int>{});

  int allocatedQuantity(String symbol) =>
      (_bySymbol[_key(symbol)] ?? const <String, int>{})
          .values.fold<int>(0, (sum, quantity) => sum + quantity);

  int unallocatedQuantity(String symbol, int holdingQuantity) =>
      holdingQuantity - allocatedQuantity(symbol);

  /// Suggested editable quantities for the allocation dialog. Existing basket
  /// assignments are retained and every remaining broker share is prefilled
  /// into the first available basket.
  static Map<String, int> suggestedBasketQuantities({
    required List<String> basketIds,
    required Map<String, int> existing,
    required int holdingQuantity,
  }) {
    if (holdingQuantity < 0) {
      throw ArgumentError.value(holdingQuantity, 'holdingQuantity');
    }
    final activeIds = <String>{};
    for (final id in basketIds) {
      final cleanId = id.trim();
      if (cleanId.isEmpty || !activeIds.add(cleanId)) {
        throw ArgumentError('Basket IDs must be non-empty and unique.');
      }
    }
    // Ignore orphaned assignments to baskets that no longer exist. They
    // aren't editable in this dialog and must not silently consume shares.
    final activeExisting = <String, int>{};
    for (final id in activeIds) {
      final quantity = existing[id] ?? 0;
      if (quantity < 0) throw ArgumentError('Existing allocations cannot be negative.');
      activeExisting[id] = quantity;
    }
    final assigned = activeExisting.values.fold<int>(0, (sum, q) => sum + q);
    final remaining = (holdingQuantity - assigned).clamp(0, holdingQuantity);
    return {
      for (var i = 0; i < basketIds.length; i++)
        basketIds[i].trim(): activeExisting[basketIds[i].trim()]! +
            (i == 0 ? remaining : 0),
    };
  }

  /// Removes a deleted basket from every symbol without changing other
  /// virtual allocations.
  void removeBasket(String basketId) {
    final id = basketId.trim();
    if (id.isEmpty) return;
    for (final symbol in _bySymbol.keys.toList()) {
      final allocations = _bySymbol[symbol]!;
      allocations.remove(id);
      if (allocations.isEmpty) _bySymbol.remove(symbol);
    }
  }

  void setAllocations({
    required String symbol,
    required int holdingQuantity,
    required Map<String, int> basketQuantities,
  }) {
    if (holdingQuantity < 0) {
      throw ArgumentError.value(holdingQuantity, 'holdingQuantity');
    }
    final clean = <String, int>{};
    final seenBasketIds = <String>{};
    for (final entry in basketQuantities.entries) {
      final basketId = entry.key.trim();
      if (basketId.isEmpty || !seenBasketIds.add(basketId)) {
        throw ArgumentError('Basket IDs must be non-empty and unique.');
      }
      if (entry.value < 0) {
        throw ArgumentError('Basket quantities cannot be negative.');
      }
      if (entry.value > 0) clean[basketId] = entry.value;
    }
    final total = clean.values.fold<int>(0, (sum, q) => sum + q);
    if (total > holdingQuantity) {
      throw ArgumentError(
        'Allocated quantity ($total) exceeds broker holding ($holdingQuantity).',
      );
    }
    final key = _key(symbol);
    if (clean.isEmpty) {
      _bySymbol.remove(key);
    } else {
      _bySymbol[key] = clean;
    }
  }

  Map<String, Object?> toJson() => {
        for (final entry in _bySymbol.entries)
          entry.key: Map<String, int>.from(entry.value),
      };

  factory PortfolioAllocationBook.fromJson(Object? raw) {
    if (raw is! Map) return PortfolioAllocationBook();
    final parsed = <String, Map<String, int>>{};
    for (final entry in raw.entries) {
      if (entry.value is! Map) continue;
      final allocations = <String, int>{};
      for (final allocation in (entry.value as Map).entries) {
        final value = allocation.value;
        if (allocation.key is String &&
            (allocation.key as String).trim().isNotEmpty &&
            value is num &&
            value.toDouble().isFinite &&
            value > 0 &&
            value % 1 == 0) {
          allocations[(allocation.key as String).trim()] = value.toInt();
        }
      }
      if (entry.key is String &&
          (entry.key as String).trim().isNotEmpty &&
          allocations.isNotEmpty) {
        parsed[(entry.key as String).trim()] = allocations;
      }
    }
    return PortfolioAllocationBook(allocations: parsed);
  }
}
