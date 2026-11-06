part of 'pos_provider.dart';

extension PosProviderTables on PosProvider {
  // --------------------------------------------------------------------------
  // Table Loading & Enriching
  // --------------------------------------------------------------------------
  Future<void> loadTables() async {
    if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
      if (_tables.isEmpty) {
        _tables = LocalStorageService().getTables();
      }
      syncTableOccupancyFromActiveOrders();
      notify();
      return;
    }

    try {
      final response = await _supabase
          .from('dining_tables')
          .select('*')
          .eq('is_active', true)
          .order('table_number', ascending: true)
          .timeout(const Duration(milliseconds: 1500));

      final List<DiningTable> rawTables =
          (response as List).map((json) => DiningTable.fromJson(json)).toList();

      _tables = rawTables;

      if (_tables.isNotEmpty) {
        LocalStorageService().saveTables(_tables);
      }

      // Synchronize table occupancy strictly from local active orders
      syncTableOccupancyFromActiveOrders();

      if (_orderType == OrderType.dineIn && _selectedTable == null && _tables.isNotEmpty) {
        _selectedTable = _tables.firstWhere(
          (t) => t.isAvailable,
          orElse: () => _tables.first,
        );
      }

      // Map table names to any currently loaded active orders
      for (int i = 0; i < _activeOrders.length; i++) {
        final o = _activeOrders[i];
        if (o.orderType == OrderType.dineIn && (o.tableDisplay == null || o.tableDisplay!.isEmpty)) {
          final tblName = getTableForOrder(o);
          if (tblName != null) {
            _activeOrders[i] = o.copyWith(tableDisplay: tblName);
          }
        }
      }

      notify();
    } catch (_) {
      OfflineSyncService().markOffline();
      if (_tables.isEmpty) {
        _tables = LocalStorageService().getTables();
      }
      syncTableOccupancyFromActiveOrders();
      notify();
    }
  }

  /// Authoritative local synchronization: Tables are marked OCCUPIED if and only if
  /// there is an active OPEN order placed on that table in the local active orders list.
  void syncTableOccupancyFromActiveOrders() {
    final activeDineInOrders = _activeOrders
        .where((o) => o.isOpen && o.orderType == OrderType.dineIn)
        .toList();

    final updatedTables = _tables.map((table) {
      final matchingOrder = activeDineInOrders.where((o) {
        if (o.tableDisplay != null && o.tableDisplay!.trim().isNotEmpty) {
          final tblName = o.tableDisplay!.trim().toLowerCase();
          final curName = table.tableName.trim().toLowerCase();
          if (tblName == curName) return true;
          if (tblName.replaceAll('table ', 't') == curName.replaceAll('table ', 't')) return true;
          if (tblName.contains(curName)) return true;
        }
        return o.id == table.activeOrderId;
      }).firstOrNull;

      if (matchingOrder != null) {
        return table.copyWith(
          status: 'OCCUPIED',
          activeOrderId: matchingOrder.id,
          activeOrderNumber: matchingOrder.orderNumber,
          activeOrderTotal: matchingOrder.totalAmount,
        );
      } else {
        return table.copyWith(
          status: 'AVAILABLE',
          activeOrderId: null,
          activeOrderNumber: null,
          activeOrderTotal: null,
        );
      }
    }).toList();

    _tables = updatedTables;
    LocalStorageService().saveTables(_tables);
    notify();
  }

  String? getTableForOrder(OrderModel order) {
    if (order.orderType != OrderType.dineIn) return null;

    if (order.tableDisplay != null && order.tableDisplay!.trim().isNotEmpty) {
      return order.tableDisplay;
    }

    // Check delivery_notes for [TABLE:xxx]
    if (order.deliveryNotes != null) {
      final tMatch = RegExp(r'\[TABLE:([^\]]+)\]', caseSensitive: false).firstMatch(order.deliveryNotes!);
      if (tMatch != null) {
        return tMatch.group(1)?.trim();
      }
    }

    // Check if any bill exists for this order with tableDisplay
    final matchingBill = _recentBills.where((b) => b.orderId == order.id).firstOrNull ??
        LocalStorageService().getBills().where((b) => b.orderId == order.id).firstOrNull;
    if (matchingBill?.tableDisplay != null && matchingBill!.tableDisplay!.trim().isNotEmpty) {
      return matchingBill.tableDisplay;
    }

    // 1. Check if any table in _tables has this order as activeOrderId
    final tablesWithOrder = _tables.where((t) => t.activeOrderId == order.id).toList();
    if (tablesWithOrder.isNotEmpty) {
      return tablesWithOrder.map((t) => t.tableName).join(' + ');
    }

    return null;
  }

  // --------------------------------------------------------------------------
  // Table Selection & Dine-In Management
  // --------------------------------------------------------------------------
  Future<void> selectTable(DiningTable? table) async {
    _orderType = OrderType.dineIn;

    if (table == null) {
      _selectedTable = null;
      notify();
      return;
    }

    // If clicking the same table that is already loaded and active, nothing to do
    if (_selectedTable?.id == table.id &&
        _currentActiveOrderId != null &&
        table.activeOrderId == _currentActiveOrderId) {
      return;
    }

    // If clicked table is occupied and has an active order, and our current cart is empty,
    // load that table's existing active order into cart.
    if ((table.isOccupied || table.isMerged) && table.activeOrderId != null && _cart.isEmpty) {
      _selectedTable = table;
      await reopenOrderById(table.activeOrderId!);
      _selectedTable = table;
    } else {
      // Assign this table to current order and KEEP the cart intact!
      _selectedTable = table;
      notify();
    }
  }

  // --------------------------------------------------------------------------
  // Table Transfer (Atomic RPC)
  // --------------------------------------------------------------------------
  Future<bool> transferTable(DiningTable fromTable, DiningTable toTable) async {
    try {
      _isLoading = true;
      notify();

      await _supabase.rpc('transfer_table', params: {
        'p_from_table_id': fromTable.id,
        'p_to_table_id': toTable.id,
      });

      await Future.wait([
        loadTables(),
        loadActiveOrders(),
      ]);

      _selectedTable = toTable;
      return true;
    } catch (e) {
      _errorMessage = 'Transfer failed: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }
}
