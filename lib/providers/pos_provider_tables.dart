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
        if (_authAssignedFloor != null && _authAssignedFloor!.isNotEmpty && _authAssignedFloor!.toLowerCase() != 'all' && _authAssignedFloor!.toLowerCase() != 'all floors') {
          final floorTables = _tables.where((t) => t.floor.trim().toLowerCase() == _authAssignedFloor!.trim().toLowerCase()).toList();
          _selectedTable = floorTables.where((t) => t.isAvailable).firstOrNull;
        }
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
        // Preserve OCCUPIED status if dining_tables authoritatively returned OCCUPIED from server
        final isRemoteOccupied = table.status.toUpperCase() == 'OCCUPIED';
        return table.copyWith(
          status: isRemoteOccupied ? 'OCCUPIED' : 'AVAILABLE',
          activeOrderId: isRemoteOccupied ? table.activeOrderId : null,
          activeOrderNumber: isRemoteOccupied ? table.activeOrderNumber : null,
          activeOrderTotal: isRemoteOccupied ? table.activeOrderTotal : null,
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
    String? orderIdToReopen = table.activeOrderId;
    if (orderIdToReopen == null && (table.isOccupied || table.isMerged)) {
      final curName = table.tableName.trim().toLowerCase();
      final matchingOrder = _activeOrders.where((o) {
        if (!o.isOpen || o.orderType != OrderType.dineIn) return false;
        if (o.tableDisplay != null && o.tableDisplay!.trim().isNotEmpty) {
          final tbl = o.tableDisplay!.trim().toLowerCase();
          return tbl == curName || tbl.replaceAll('table ', 't') == curName.replaceAll('table ', 't');
        }
        return false;
      }).firstOrNull;
      orderIdToReopen = matchingOrder?.id;
    }

    // Remote fallback if active order wasn't mapped locally yet
    if (orderIdToReopen == null && (table.isOccupied || table.isMerged) && hasSupabaseClient) {
      try {
        final remote = await _supabase
            .from('orders')
            .select('id')
            .eq('status', 'OPEN')
            .eq('order_type', 'DINE_IN')
            .ilike('table_display', table.tableName)
            .limit(1);
        if (remote.isNotEmpty) {
          orderIdToReopen = remote.first['id'] as String?;
        }
      } catch (_) {}
    }

    if ((table.isOccupied || table.isMerged) && orderIdToReopen != null && _cart.isEmpty) {
      _selectedTable = table;
      await reopenOrderById(orderIdToReopen);
      _selectedTable = table;
    } else {
      // Assign this table to current order and KEEP the cart intact!
      _selectedTable = table;
      notify();
    }
  }

  /// Smoothly appends current cart items into an existing occupied table's running order.
  /// Preserves printed quantities on existing items so only newly added items are printed on delta KOT!
  Future<bool> appendCartToTable(DiningTable table) async {
    String? orderIdToReopen = table.activeOrderId;
    if (orderIdToReopen == null && (table.isOccupied || table.isMerged)) {
      final curName = table.tableName.trim().toLowerCase();
      final matchingOrder = _activeOrders.where((o) {
        if (!o.isOpen || o.orderType != OrderType.dineIn) return false;
        if (o.tableDisplay != null && o.tableDisplay!.trim().isNotEmpty) {
          final tbl = o.tableDisplay!.trim().toLowerCase();
          return tbl == curName || tbl.replaceAll('table ', 't') == curName.replaceAll('table ', 't');
        }
        return false;
      }).firstOrNull;
      orderIdToReopen = matchingOrder?.id;
    }

    if (orderIdToReopen == null && hasSupabaseClient) {
      try {
        final remote = await _supabase
            .from('orders')
            .select('id')
            .eq('status', 'OPEN')
            .eq('order_type', 'DINE_IN')
            .ilike('table_display', table.tableName)
            .limit(1);
        if (remote.isNotEmpty) {
          orderIdToReopen = remote.first['id'] as String?;
        }
      } catch (_) {}
    }

    if (orderIdToReopen == null) {
      _errorMessage = 'Could not find active order for ${table.tableName}.';
      notify();
      return false;
    }

    // Capture the newly selected cart items before reopening
    final pendingItems = List<OrderItem>.from(_cart);

    // Reopen the existing table's order into the cart
    await reopenOrderById(orderIdToReopen);

    // Append the newly selected items
    for (final newItem in pendingItems) {
      final existingIdx = _cart.indexWhere((it) => it.productId == newItem.productId && it.notes == newItem.notes);
      if (existingIdx != -1) {
        final existingItem = _cart[existingIdx];
        _cart[existingIdx] = existingItem.copyWith(
          quantity: existingItem.quantity + newItem.quantity,
          // printedQuantity stays unchanged!
        );
      } else {
        _cart.add(newItem.copyWith(printedQuantity: 0));
      }
    }

    _selectedTable = table;
    notify();
    return true;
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

  // --------------------------------------------------------------------------
  // Admin Table CRUD Operations
  // --------------------------------------------------------------------------

  /// Admin method: Create a new dining table
  Future<bool> createTable({
    required int tableNumber,
    required String tableName,
    required int capacity,
    required String floor,
  }) async {
    // 1. Validation
    if (_tables.any((t) => t.tableNumber == tableNumber)) {
      _errorMessage = 'Table #$tableNumber already exists. Please choose a different number.';
      notify();
      return false;
    }

    final newTable = DiningTable(
      id: UuidUtil.newUuid(),
      tableNumber: tableNumber,
      tableName: tableName.trim().isEmpty ? 'Table $tableNumber' : tableName.trim(),
      capacity: capacity > 0 ? capacity : 4,
      status: 'AVAILABLE',
      isActive: true,
      floor: floor.trim().isEmpty ? 'Ground Floor' : floor.trim(),
    );

    _tables.add(newTable);
    _tables.sort((a, b) => a.tableNumber.compareTo(b.tableNumber));
    await LocalStorageService().saveTables(_tables);
    notify();

    if (OfflineSyncService().isOnline && hasSupabaseClient) {
      try {
        await _supabase.from('dining_tables').insert({
          'id': newTable.id,
          'table_number': newTable.tableNumber,
          'table_name': newTable.tableName,
          'capacity': newTable.capacity,
          'status': 'AVAILABLE',
          'is_active': true,
          'floor': newTable.floor,
        }).timeout(const Duration(seconds: 4));
      } catch (e) {
        debugPrint('[PosProvider] createTable Supabase error: $e');
      }
    }
    return true;
  }

  /// Admin method: Edit an existing dining table (Name, capacity, floor, table number)
  Future<bool> editTable({
    required String tableId,
    required String tableName,
    required int capacity,
    required String floor,
    int? tableNumber,
  }) async {
    final idx = _tables.indexWhere((t) => t.id == tableId);
    if (idx < 0) return false;

    // If changing table number, verify it's not taken by another table
    if (tableNumber != null && tableNumber != _tables[idx].tableNumber) {
      if (_tables.any((t) => t.id != tableId && t.tableNumber == tableNumber)) {
        _errorMessage = 'Table #$tableNumber is already in use by another table.';
        notify();
        return false;
      }
    }

    final existing = _tables[idx];
    final updated = existing.copyWith(
      tableNumber: tableNumber ?? existing.tableNumber,
      tableName: tableName.trim().isEmpty ? existing.tableName : tableName.trim(),
      capacity: capacity > 0 ? capacity : existing.capacity,
      floor: floor.trim().isEmpty ? existing.floor : floor.trim(),
    );

    _tables[idx] = updated;
    _tables.sort((a, b) => a.tableNumber.compareTo(b.tableNumber));
    if (_selectedTable?.id == tableId) {
      _selectedTable = updated;
    }
    await LocalStorageService().saveTables(_tables);
    notify();

    if (OfflineSyncService().isOnline && hasSupabaseClient) {
      try {
        await _supabase.from('dining_tables').update({
          'table_name': updated.tableName,
          'capacity': updated.capacity,
          'floor': updated.floor,
          if (tableNumber != null) 'table_number': updated.tableNumber,
        }).eq('id', tableId).timeout(const Duration(seconds: 4));
      } catch (e) {
        debugPrint('[PosProvider] editTable Supabase error: $e');
      }
    }
    return true;
  }

  /// Admin method: Delete a dining table
  Future<bool> deleteTable(String tableId) async {
    final idx = _tables.indexWhere((t) => t.id == tableId);
    if (idx < 0) return false;

    final table = _tables[idx];
    if (table.isOccupied) {
      _errorMessage = 'Cannot delete "${table.tableName}" because it currently has an active order!';
      notify();
      return false;
    }

    _tables.removeAt(idx);
    if (_selectedTable?.id == tableId) {
      _selectedTable = null;
    }
    await LocalStorageService().saveTables(_tables);
    notify();

    if (OfflineSyncService().isOnline && hasSupabaseClient) {
      try {
        await _supabase
            .from('dining_tables')
            .delete()
            .eq('id', tableId)
            .timeout(const Duration(seconds: 4));
      } catch (e) {
        debugPrint('[PosProvider] deleteTable Supabase error: $e');
      }
    }
    return true;
  }
}
